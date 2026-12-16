#import "MLCursorActivityMonitor.h"

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <sqlite3.h>
#include <libproc.h>
#include <math.h>
#include <sys/stat.h>
#include <sys/sysctl.h>

NSNotificationName const MLCursorActivityDidChangeNotification =
    @"MLCursorActivityDidChangeNotification";
NSNotificationName const MLCursorTurnEndedNotification =
    @"MLCursorTurnEndedNotification";

NSString * const MLCursorTurnEndedLabelKey = @"label";
NSString * const MLCursorTurnEndedOutcomeKey = @"outcome";
NSString * const MLCursorTurnEndedWindowIDsKey = @"windowIDs";

static NSString *const MLCursorBundleIdentifier = @"com.todesktop.230313mzl4w4u92";
static NSString *const MLCursorWorkspaceLabelKey = @"CURSOR_WORKSPACE_LABEL";
static NSString *const MLCursorExtensionHostRoleKey = @"CURSOR_EXTENSION_HOST_ROLE";

static const NSTimeInterval MLCursorScanInterval = 1.0;
/** How long success/error chip flash stays after Busy→Idle. */
static const NSTimeInterval MLCursorAttentionDuration = 10.0;
static const NSTimeInterval MLCursorProcessCache = 3.0;
/** Re-probe extension-host env quickly when the last scan found nothing. */
static const NSTimeInterval MLCursorProcessEmptyRetry = 0.75;
static const NSTimeInterval MLCursorGrowingWindow = 3.0;
static const NSTimeInterval MLCursorCatchUpGap = 2.5;
static const NSTimeInterval MLCursorAssistantGrace = 25.0;
static const NSTimeInterval MLCursorAgentExecWindow = 10.0 * 60.0;
static const NSTimeInterval MLCursorUserAwaitWindow = 45.0 * 60.0;
static const NSTimeInterval MLCursorSideWindow = 60.0;
static const NSTimeInterval MLCursorTerminalWindow = 30.0;
static const NSTimeInterval MLCursorTerminalFreshStart = 120.0;
static const NSTimeInterval MLCursorAgentStoreWindow = 20.0;
static const long long MLCursorAgentStoreGrowth = 2048;
static const NSTimeInterval MLCursorParentlessWindow = 180.0;
static const NSTimeInterval MLCursorActiveTurnWindow = 45.0 * 60.0;
/**
 * composerData stays Busy only while checkpoint/lastUpdated is fresh.
 * unfinishedRunAt often lingers after a turn ends — do not key off its age alone.
 */
static const NSTimeInterval MLCursorComposerActiveWindow = 55.0;
/** Keep Busy briefly after the last composer heartbeat to avoid flicker. */
static const NSTimeInterval MLCursorComposerHangover = 3.0;
/** Ignore tool bubbles whose createdAt is older than this (stale "loading"). */
static const NSTimeInterval MLCursorComposerLoadingMaxAge = 90.0;
static const NSUInteger MLCursorCandidateLimit = 12;
static const NSUInteger MLCursorSessionDirLimit = 20;
static const NSUInteger MLCursorTailBytes = 64 * 1024;

static NSString *MLCursorPathOverride(const char *name, NSString *fallback) {
    const char *value = getenv(name);
    if (value && value[0] != '\0') {
        return @(value);
    }
    return fallback;
}

static NSTimeInterval MLCursorNow(void) {
    return [NSDate date].timeIntervalSince1970;
}

static BOOL MLCursorReadStat(NSString *path, int64_t *size, NSTimeInterval *mtime) {
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        return NO;
    }
    if (size) {
        *size = (int64_t)st.st_size;
    }
    if (mtime) {
        *mtime = (NSTimeInterval)st.st_mtimespec.tv_sec +
                 (NSTimeInterval)st.st_mtimespec.tv_nsec / 1000000000.0;
    }
    return YES;
}

static BOOL MLCursorIsASCIISpace(uint8_t c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

@class MLCursorTail;

@interface MLCursorFileSample : NSObject
@property (nonatomic, assign) int64_t size;
@property (nonatomic, assign) NSTimeInterval mtime;
@property (nonatomic, assign) NSTimeInterval sampledAt;
/** -1 when there is no active turn_ended anchor. */
@property (nonatomic, assign) int64_t sizeAtTurnEnded;
/** Cached tail so unchanged files are not re-read every second. */
@property (nonatomic, strong) MLCursorTail *tail;
@end

@implementation MLCursorFileSample
@end

@interface MLCursorTail : NSObject
@property (nonatomic, assign) BOOL sawTurnEnded;
@property (nonatomic, copy) NSString *endedStatus;
@property (nonatomic, copy) NSString *endedError;
@property (nonatomic, copy) NSString *lastLineKind;
@property (nonatomic, assign) BOOL hasIncompleteTrailer;
@end

@implementation MLCursorTail
@end

@interface MLCursorActivityMonitor ()
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@property (nonatomic, strong) dispatch_source_t timer;
@property (atomic, assign) BOOL running;

@property (copy, readwrite) NSSet<NSString *> *busyLabels;
@property (copy, readwrite) NSSet<NSString *> *openLabels;
@property (copy, readwrite) NSSet<NSNumber *> *busyWindowIDs;

/** lowercased label -> roles (agent-exec / user / …). Scan queue only. */
@property (nonatomic, strong) NSDictionary<NSString *, NSSet<NSString *> *> *rolesByLabel;
@property (nonatomic, assign) NSTimeInterval lastProcessScan;
@property (nonatomic, assign) NSTimeInterval lastGoodLabelsAt;

@property (nonatomic, strong) NSMutableDictionary<NSString *, MLCursorFileSample *> *samples;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *agentStoreSizes;
@property (nonatomic, assign) NSTimeInterval lastPrune;

@property (nonatomic, copy) NSString *projectsRoot;
@property (nonatomic, copy) NSString *agentStoresRoot;
@property (nonatomic, copy) NSString *globalStateDB;
@property (nonatomic, copy) NSString *workspaceStorageRoot;
@property (nonatomic, copy) NSString *storageJSONPath;
/** CGWindowID → lowercased workspace label (from windowsState bounds). */
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *windowIDLabels;
@property (nonatomic, assign) NSTimeInterval lastWindowMapAt;
@property (nonatomic, assign) time_t storageJSONMtime;

/** Cached composer busy labels; refreshed when state.vscdb(-wal) changes. */
@property (nonatomic, copy) NSSet<NSString *> *composerBusyLabels;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *composerInfos;
/** workspaceId (hash) -> lowercased project label. */
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *workspaceLabelsById;
@property (nonatomic, assign) time_t composerDBMtime;
@property (nonatomic, assign) off_t composerDBSize;
@property (nonatomic, assign) time_t composerWalMtime;
@property (nonatomic, assign) off_t composerWalSize;
@property (nonatomic, assign) NSTimeInterval lastComposerRead;
/** label -> last time composer reported busy (hangover). */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *composerBusyUntil;
/**
 * label -> @{ outcome: NSNumber(MLCursorTurnOutcome), until: NSNumber(epoch) }.
 * Written on Busy→Idle; cleared when the label goes Busy again or expires.
 */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *recentTurnEnds;
@end

@implementation MLCursorActivityMonitor

@synthesize busyLabels = _busyLabels;
@synthesize openLabels = _openLabels;
@synthesize busyWindowIDs = _busyWindowIDs;

- (instancetype)init {
    self = [super init];
    if (self) {
        _scanQueue = dispatch_queue_create("com.meetrice.meolaunch.cursor-activity",
                                           DISPATCH_QUEUE_SERIAL);
        _busyLabels = [NSSet set];
        _openLabels = [NSSet set];
        _busyWindowIDs = [NSSet set];
        _rolesByLabel = @{};
        _samples = [NSMutableDictionary dictionary];
        _agentStoreSizes = [NSMutableDictionary dictionary];
        _composerBusyLabels = [NSSet set];
        _composerInfos = [NSMutableDictionary dictionary];
        _workspaceLabelsById = @{};
        _composerBusyUntil = [NSMutableDictionary dictionary];
        _recentTurnEnds = [NSMutableDictionary dictionary];
        _windowIDLabels = @{};
        _projectsRoot = MLCursorPathOverride(
            "ML_CURSOR_PROJECTS_ROOT",
            [NSHomeDirectory() stringByAppendingPathComponent:@".cursor/projects"]);
        _agentStoresRoot = MLCursorPathOverride(
            "ML_CURSOR_AGENT_STORES_ROOT",
            [NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/Cursor/AgentStores/cursor_agent_stores"]);
        _globalStateDB = MLCursorPathOverride(
            "ML_CURSOR_GLOBAL_STATE_DB",
            [NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/Cursor/User/globalStorage/state.vscdb"]);
        _workspaceStorageRoot = MLCursorPathOverride(
            "ML_CURSOR_WORKSPACE_STORAGE",
            [NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/Cursor/User/workspaceStorage"]);
        _storageJSONPath = MLCursorPathOverride(
            "ML_CURSOR_STORAGE_JSON",
            [NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/Cursor/User/globalStorage/storage.json"]);
        _running = NO;
    }
    return self;
}

- (void)dealloc {
    dispatch_source_t timer = _timer;
    if (timer) {
        dispatch_source_cancel(timer);
        _timer = nil;
    }
}

- (void)start {
    if (self.running) {
        return;
    }
    self.running = YES;
    self.lastProcessScan = 0;
    self.lastGoodLabelsAt = 0;

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                     self.scanQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(MLCursorScanInterval * NSEC_PER_SEC),
                              (uint64_t)(0.2 * NSEC_PER_SEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.running) {
            return;
        }
        [self scan];
    });
    self.timer = timer;
    dispatch_resume(timer);
}

- (void)stop {
    self.running = NO;
    dispatch_source_t timer = self.timer;
    if (timer) {
        dispatch_source_cancel(timer);
        self.timer = nil;
    }
    @synchronized (self) {
        [self.recentTurnEnds removeAllObjects];
    }
    [self updateBusyLabels:[NSSet set] openLabels:[NSSet set] busyWindowIDs:[NSSet set]];
}

#pragma mark - Public state

- (BOOL)hasAnyBusy {
    return self.busyLabels.count > 0;
}

- (BOOL)hasAnyAttention {
    NSTimeInterval now = MLCursorNow();
    @synchronized (self) {
        for (NSString *label in self.recentTurnEnds) {
            NSDictionary *info = self.recentTurnEnds[label];
            if ([info[@"until"] doubleValue] > now) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isBusyForWindowTitle:(NSString *)title {
    return [self isBusyForWindowID:0 title:title];
}

- (BOOL)titleLooksGenericCursor:(NSString *)title {
    if (title.length == 0) {
        return YES;
    }
    NSString *trimmed =
        [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return YES;
    }
    return [trimmed caseInsensitiveCompare:@"Cursor"] == NSOrderedSame ||
           [trimmed caseInsensitiveCompare:@"Cursor.app"] == NSOrderedSame;
}

- (BOOL)isBusyForWindowID:(CGWindowID)windowID title:(NSString *)title {
    NSSet<NSString *> *busy = self.busyLabels;
    if (busy.count == 0) {
        return NO;
    }

    /*
     * Title project prefix wins over windowID→folder geometry. Wrong geometry
     * used to mark every maximized Cursor window as the same busy project.
     */
    if (![self titleLooksGenericCursor:title]) {
        NSString *prefix = [self projectPrefixFromTitle:title];
        if (prefix.length > 0) {
            if ([busy containsObject:prefix]) {
                return YES;
            }
            /* Named project that is not busy — do not inherit another label via wid. */
            return NO;
        }
    }

    if (windowID != 0 && [self.busyWindowIDs containsObject:@(windowID)]) {
        return YES;
    }
    if (windowID != 0) {
        NSString *mapped = self.windowIDLabels[@(windowID)];
        if (mapped.length > 0 && [busy containsObject:mapped]) {
            return YES;
        }
    }
    return NO;
}

- (NSString *)matchedLabelForWindowID:(CGWindowID)windowID title:(NSString *)title {
    NSMutableSet<NSString *> *pool = [NSMutableSet setWithSet:self.openLabels];
    [pool unionSet:self.busyLabels];
    @synchronized (self) {
        [pool unionSet:[NSSet setWithArray:self.recentTurnEnds.allKeys]];
    }
    [pool unionSet:[NSSet setWithArray:self.windowIDLabels.allValues]];

    /* Prefer chip title project name — geometry map is secondary. */
    if (![self titleLooksGenericCursor:title]) {
        NSString *prefix = [self projectPrefixFromTitle:title];
        if (prefix.length > 0) {
            if ([pool containsObject:prefix]) {
                return prefix;
            }
            /* Exact title prefix even if not in pool yet (attention just fired). */
            @synchronized (self) {
                if (self.recentTurnEnds[prefix]) {
                    return prefix;
                }
            }
            if ([self.busyLabels containsObject:prefix]) {
                return prefix;
            }
        }
    }

    if (windowID != 0) {
        NSString *mapped = self.windowIDLabels[@(windowID)];
        if (mapped.length > 0) {
            return mapped;
        }
        /* Attention recorded against this wid when the turn ended. */
        @synchronized (self) {
            for (NSString *label in self.recentTurnEnds) {
                NSArray *wids = self.recentTurnEnds[label][@"windowIDs"];
                if ([wids isKindOfClass:[NSArray class]] && [wids containsObject:@(windowID)]) {
                    return label;
                }
            }
        }
    }
    return nil;
}

- (BOOL)attentionOutcomeForWindowID:(CGWindowID)windowID
                              title:(NSString *)title
                            outcome:(MLCursorTurnOutcome *)outcome
                        expiresAt:(NSTimeInterval *)expiresAt {
    NSTimeInterval now = MLCursorNow();
    @synchronized (self) {
        [self pruneExpiredAttentionsAt:now];

        /* 1) Direct wid recorded at Busy→Idle (most precise). */
        if (windowID != 0) {
            for (NSString *label in self.recentTurnEnds) {
                NSDictionary *info = self.recentTurnEnds[label];
                NSArray *wids = info[@"windowIDs"];
                if (![wids isKindOfClass:[NSArray class]] ||
                    ![wids containsObject:@(windowID)]) {
                    continue;
                }
                NSTimeInterval until = [info[@"until"] doubleValue];
                if (until <= now) {
                    continue;
                }
                if (outcome) {
                    *outcome = (MLCursorTurnOutcome)[info[@"outcome"] integerValue];
                }
                if (expiresAt) {
                    *expiresAt = until;
                }
                return YES;
            }
        }
    }

    NSString *label = [self matchedLabelForWindowID:windowID title:title];
    if (label.length == 0) {
        return NO;
    }
    @synchronized (self) {
        NSDictionary *info = self.recentTurnEnds[label];
        if (!info) {
            return NO;
        }
        NSTimeInterval until = [info[@"until"] doubleValue];
        if (until <= now) {
            [self.recentTurnEnds removeObjectForKey:label];
            return NO;
        }
        /*
         * If this turn-end listed specific windowIDs, only those chips flash.
         * Title/geometry fallback must not light sibling Cursor windows.
         */
        NSArray *wids = info[@"windowIDs"];
        if ([wids isKindOfClass:[NSArray class]] && wids.count > 0) {
            if (windowID == 0 || ![wids containsObject:@(windowID)]) {
                /* Allow title exact match when wid map was empty at end time. */
                if ([self titleLooksGenericCursor:title] ||
                    ![[self projectPrefixFromTitle:title] isEqualToString:label]) {
                    return NO;
                }
            }
        }
        if (outcome) {
            *outcome = (MLCursorTurnOutcome)[info[@"outcome"] integerValue];
        }
        if (expiresAt) {
            *expiresAt = until;
        }
        return YES;
    }
}

- (BOOL)anyAttentionOutcome:(MLCursorTurnOutcome *)outcome
                  expiresAt:(NSTimeInterval *)expiresAt {
    NSTimeInterval now = MLCursorNow();
    @synchronized (self) {
        [self pruneExpiredAttentionsAt:now];
        NSString *bestLabel = nil;
        NSTimeInterval bestUntil = 0;
        for (NSString *label in self.recentTurnEnds) {
            NSDictionary *info = self.recentTurnEnds[label];
            NSTimeInterval until = [info[@"until"] doubleValue];
            if (until > bestUntil) {
                bestUntil = until;
                bestLabel = label;
            }
        }
        if (bestLabel.length == 0) {
            return NO;
        }
        if (outcome) {
            *outcome = (MLCursorTurnOutcome)
                [self.recentTurnEnds[bestLabel][@"outcome"] integerValue];
        }
        if (expiresAt) {
            *expiresAt = bestUntil;
        }
        return YES;
    }
}

- (void)clearAttentionForWindowID:(CGWindowID)windowID title:(NSString *)title {
    NSString *label = [self matchedLabelForWindowID:windowID title:title];
    if (label.length == 0) {
        return;
    }
    @synchronized (self) {
        [self.recentTurnEnds removeObjectForKey:label];
    }
}

- (void)pruneExpiredAttentionsAt:(NSTimeInterval)now {
    /* Caller must hold @synchronized(self) when concurrent with public readers. */
    for (NSString *label in self.recentTurnEnds.allKeys) {
        if ([self.recentTurnEnds[label][@"until"] doubleValue] <= now) {
            [self.recentTurnEnds removeObjectForKey:label];
        }
    }
}

- (NSString *)projectPrefixFromTitle:(NSString *)title {
    NSString *normalized =
        [[title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            lowercaseString];
    NSArray<NSString *> *separators =
        @[ @" - ", @" — ", @" – ", @" | ", @" · ", @" —", @" –" ];
    NSUInteger best = NSNotFound;
    for (NSString *sep in separators) {
        NSRange range = [normalized rangeOfString:sep];
        if (range.location != NSNotFound &&
            (best == NSNotFound || range.location < best)) {
            best = range.location;
        }
    }
    if (best != NSNotFound) {
        return [[normalized substringToIndex:best]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    return normalized;
}

- (BOOL)isLabelBoundary:(unichar)ch {
    return ch == ' ' || ch == '\t' || ch == '-' || ch == 0x2014 || ch == 0x2013 ||
           ch == 0x00B7 || ch == '|' || ch == '/' || ch == ':' || ch == '(' || ch == '[';
}

- (BOOL)title:(NSString *)title startsWithLabel:(NSString *)label {
    if (title.length <= label.length || ![title hasPrefix:label]) {
        return NO;
    }
    return [self isLabelBoundary:[title characterAtIndex:label.length]];
}

- (BOOL)title:(NSString *)title containsLabel:(NSString *)label {
    NSRange range = [title rangeOfString:label];
    if (range.location == NSNotFound || range.length == 0) {
        return NO;
    }
    BOOL leftOK = (range.location == 0) ||
                  [self isLabelBoundary:[title characterAtIndex:range.location - 1]];
    NSUInteger end = NSMaxRange(range);
    BOOL rightOK = (end >= title.length) ||
                   [self isLabelBoundary:[title characterAtIndex:end]];
    return leftOK && rightOK;
}

- (void)updateBusyLabels:(NSSet<NSString *> *)busy
              openLabels:(NSSet<NSString *> *)open
           busyWindowIDs:(NSSet<NSNumber *> *)busyWindowIDs {
    NSSet<NSString *> *old = self.busyLabels;
    NSSet<NSNumber *> *oldWids = self.busyWindowIDs;
    NSSet<NSString *> *nextBusy = busy ?: [NSSet set];
    NSSet<NSNumber *> *nextWids = busyWindowIDs ?: [NSSet set];
    BOOL changed = ![old isEqualToSet:nextBusy] || ![oldWids isEqualToSet:nextWids];
    if (changed) {
        self.busyLabels = nextBusy;
        self.busyWindowIDs = nextWids;
    }
    self.openLabels = open ?: [NSSet set];
    if (changed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
                postNotificationName:MLCursorActivityDidChangeNotification
                              object:self];
        });
    }
}

#pragma mark - Scan

- (void)scan {
    if (!self.running) {
        return;
    }
    @autoreleasepool {
        NSArray<NSRunningApplication *> *apps =
            [NSRunningApplication runningApplicationsWithBundleIdentifier:MLCursorBundleIdentifier];
        if (apps.count == 0) {
            self.rolesByLabel = @{};
            self.composerBusyLabels = [NSSet set];
            self.workspaceLabelsById = @{};
            self.windowIDLabels = @{};
            [self.composerInfos removeAllObjects];
            [self.composerBusyUntil removeAllObjects];
            @synchronized (self) {
                [self.recentTurnEnds removeAllObjects];
            }
            NSSet *empty = [NSSet set];
            [self updateBusyLabels:empty openLabels:empty busyWindowIDs:empty];
            [self writeDebugSignalsWithOpen:empty busy:empty infos:@{}];
            return;
        }

        NSTimeInterval now = MLCursorNow();
        @synchronized (self) {
            [self pruneExpiredAttentionsAt:now];
        }
        NSSet<NSString *> *previousBusy = [self.busyLabels copy] ?: [NSSet set];
        NSSet<NSNumber *> *previousBusyWids = [self.busyWindowIDs copy] ?: [NSSet set];
        [self refreshProcessesIfNeededAt:now];
        NSSet<NSString *> *composerBusy = [self refreshComposerBusyAt:now];
        NSMutableSet<NSString *> *open = [NSMutableSet setWithSet:self.openLabels];
        /* Only promote Busy composer labels into open — not every historical
           workspace that still has a composerData row. */
        [open unionSet:composerBusy];
        [open unionSet:self.composerBusyLabels];

        NSMutableSet<NSString *> *busy = [NSMutableSet setWithSet:composerBusy];
        NSMutableDictionary<NSString *, NSDictionary *> *infos =
            [NSMutableDictionary dictionaryWithDictionary:self.composerInfos];

        if (open.count > 0) {
            NSDictionary<NSString *, NSArray<NSString *> *> *dirsByLabel =
                [self projectDirsByLabelWithOpenLabels:open];
            for (NSString *label in dirsByLabel) {
                NSDictionary *info = nil;
                if ([self labelIsBusy:label projectDirs:dirsByLabel[label] now:now info:&info]) {
                    [busy addObject:label];
                    if (info && !infos[label]) {
                        infos[label] = info;
                    } else if (info && infos[label]) {
                        /* Prefer composer reason when both fire; keep transcript as note. */
                        NSMutableDictionary *merged =
                            [NSMutableDictionary dictionaryWithDictionary:infos[label]];
                        merged[@"transcript"] = info[@"reason"] ?: @"transcript";
                        if (info[@"endedStatus"]) {
                            merged[@"endedStatus"] = info[@"endedStatus"];
                        }
                        if (info[@"endedError"]) {
                            merged[@"endedError"] = info[@"endedError"];
                        }
                        infos[label] = merged;
                    }
                } else if (info) {
                    if (!infos[label]) {
                        infos[label] = info;
                    } else {
                        NSMutableDictionary *merged =
                            [NSMutableDictionary dictionaryWithDictionary:infos[label]];
                        if (info[@"endedStatus"]) {
                            merged[@"endedStatus"] = info[@"endedStatus"];
                        }
                        if (info[@"endedError"]) {
                            merged[@"endedError"] = info[@"endedError"];
                        }
                        if (info[@"kind"]) {
                            merged[@"kind"] = info[@"kind"];
                        }
                        infos[label] = merged;
                    }
                }
            }
        }

        /* Composer hangover: stay Busy a few seconds after the last heartbeat. */
        for (NSString *label in self.composerBusyUntil.allKeys) {
            NSTimeInterval until = [self.composerBusyUntil[label] doubleValue];
            if (now <= until) {
                [busy addObject:label];
                [open addObject:label];
            } else {
                [self.composerBusyUntil removeObjectForKey:label];
            }
        }

        [self refreshWindowIDLabelsIfNeededAt:now];
        NSMutableSet<NSNumber *> *busyWids = [NSMutableSet set];
        for (NSNumber *wid in self.windowIDLabels) {
            NSString *label = self.windowIDLabels[wid];
            if (label.length > 0 && [busy containsObject:label]) {
                [busyWids addObject:wid];
            }
        }

        /* Busy→Idle edges (after hangover) → attention flash. */
        NSMutableSet<NSString *> *ended = [previousBusy mutableCopy];
        [ended minusSet:busy];
        NSMutableArray<NSDictionary *> *endedEvents = [NSMutableArray array];
        @synchronized (self) {
            /* New Busy clears stale attention for that label. */
            for (NSString *label in busy) {
                [self.recentTurnEnds removeObjectForKey:label];
            }
            for (NSString *label in ended) {
                if (label.length == 0) {
                    continue;
                }
                MLCursorTurnOutcome outcome = [self outcomeForEndedLabel:label infos:infos];
                /* Cancelled still flashes as success (blue/green), not red. */
                if (outcome == MLCursorTurnOutcomeCancelled) {
                    outcome = MLCursorTurnOutcomeSuccess;
                }
                NSMutableArray<NSNumber *> *wids = [NSMutableArray array];
                /* Prefer wids that were actually Busy for this label last tick. */
                for (NSNumber *wid in previousBusyWids) {
                    NSString *mapped = self.windowIDLabels[wid];
                    if ([mapped isEqualToString:label]) {
                        [wids addObject:wid];
                    }
                }
                if (wids.count == 0) {
                    for (NSNumber *wid in self.windowIDLabels) {
                        if ([self.windowIDLabels[wid] isEqualToString:label]) {
                            [wids addObject:wid];
                        }
                    }
                }
                self.recentTurnEnds[label] = @{
                    @"outcome" : @(outcome),
                    @"until" : @(now + MLCursorAttentionDuration),
                    @"windowIDs" : [wids copy],
                };
                [endedEvents addObject:@{
                    MLCursorTurnEndedLabelKey : label,
                    MLCursorTurnEndedOutcomeKey : @(outcome),
                    MLCursorTurnEndedWindowIDsKey : [wids copy],
                }];
            }
        }
        for (NSDictionary *userInfo in endedEvents) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:MLCursorTurnEndedNotification
                                  object:self
                                userInfo:userInfo];
            });
        }

        [self updateBusyLabels:busy openLabels:open busyWindowIDs:busyWids];
        [self writeDebugSignalsWithOpen:open busy:busy infos:infos];
        [self pruneAt:now];
    }
}

- (BOOL)errorTextLooksCancelled:(NSString *)text {
    if (text.length == 0) {
        return NO;
    }
    NSString *lower = text.lowercaseString;
    if ([lower containsString:@"composer_abort"]) {
        return YES;
    }
    if ([lower containsString:@"abort_controller"]) {
        return YES;
    }
    if ([lower containsString:@"cancelled"] || [lower containsString:@"canceled"]) {
        return YES;
    }
    if ([lower containsString:@"new_message_submitted"]) {
        return YES;
    }
    return NO;
}

- (MLCursorTurnOutcome)outcomeForEndedLabel:(NSString *)label
                                      infos:(NSDictionary<NSString *, NSDictionary *> *)infos {
    NSDictionary *info = infos[label];
    NSString *endedStatus = info[@"endedStatus"];
    if ([endedStatus isKindOfClass:[NSString class]] && endedStatus.length > 0) {
        NSString *lower = endedStatus.lowercaseString;
        if ([lower isEqualToString:@"success"] || [lower isEqualToString:@"completed"]) {
            return MLCursorTurnOutcomeSuccess;
        }
        if ([lower isEqualToString:@"error"] || [lower isEqualToString:@"failed"]) {
            NSString *err = info[@"endedError"];
            if ([self errorTextLooksCancelled:err] ||
                [self errorTextLooksCancelled:endedStatus]) {
                return MLCursorTurnOutcomeCancelled;
            }
            return MLCursorTurnOutcomeError;
        }
        if ([lower isEqualToString:@"cancelled"] || [lower isEqualToString:@"canceled"] ||
            [lower isEqualToString:@"aborted"]) {
            return MLCursorTurnOutcomeCancelled;
        }
    }

    NSString *kind = info[@"kind"];
    if ([kind isKindOfClass:[NSString class]]) {
        NSString *lower = kind.lowercaseString;
        if ([lower isEqualToString:@"completed"]) {
            return MLCursorTurnOutcomeSuccess;
        }
        if ([lower isEqualToString:@"turn_ended"]) {
            return MLCursorTurnOutcomeSuccess;
        }
    }

    /* NAL composer often stays "aborted" after a normal finish — treat as success. */
    return MLCursorTurnOutcomeSuccess;
}

- (void)refreshProcessesIfNeededAt:(NSTimeInterval)now {
    NSTimeInterval minGap = (self.rolesByLabel.count > 0) ? MLCursorProcessCache
                                                          : MLCursorProcessEmptyRetry;
    if ((now - self.lastProcessScan) < minGap) {
        return;
    }
    self.lastProcessScan = now;
    NSDictionary<NSString *, NSSet<NSString *> *> *roles = [self scanCursorHosts];
    if (roles.count > 0) {
        self.rolesByLabel = roles;
        self.lastGoodLabelsAt = now;
        NSMutableSet<NSString *> *open = [NSMutableSet setWithArray:roles.allKeys];
        [open unionSet:self.composerBusyLabels];
        [self updateBusyLabels:self.busyLabels
                    openLabels:open
                 busyWindowIDs:self.busyWindowIDs];
        return;
    }
    /* A transient /proc read failure should not hide an open workspace. */
    if (self.rolesByLabel.count > 0 && (now - self.lastGoodLabelsAt) < 5.0) {
        return;
    }
    self.rolesByLabel = @{};
    /* Keep composer-derived Busy labels visible even if env scan failed. */
    [self updateBusyLabels:self.busyLabels
                openLabels:self.composerBusyLabels
             busyWindowIDs:self.busyWindowIDs];
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)projectDirsByLabelWithOpenLabels:
    (NSSet<NSString *> *)open {
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *out =
        [NSMutableDictionary dictionary];
    NSArray<NSString *> *names =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.projectsRoot error:NULL];
    for (NSString *slug in names ?: @[]) {
        if ([slug hasPrefix:@"."]) {
            continue;
        }
        NSString *label = [self labelForSlug:slug openLabels:open];
        if (label.length == 0 || ![open containsObject:label]) {
            continue;
        }
        NSString *path = [self.projectsRoot stringByAppendingPathComponent:slug];
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] || !isDir) {
            continue;
        }
        NSMutableArray *arr = out[label];
        if (!arr) {
            arr = [NSMutableArray array];
            out[label] = arr;
        }
        [arr addObject:path];
    }
    return out;
}

- (NSString *)labelForSlug:(NSString *)slug openLabels:(NSSet<NSString *> *)open {
    NSString *lowerSlug = slug.lowercaseString;
    NSString *best = nil;
    for (NSString *label in open) {
        if ([lowerSlug isEqualToString:label]) {
            return label;
        }
        NSString *needle = [@"-" stringByAppendingString:label];
        if ([lowerSlug hasSuffix:needle] &&
            (best.length == 0 || label.length > best.length)) {
            best = label;
        }
    }
    if (best.length > 0) {
        return best;
    }
    NSString *last = [[slug componentsSeparatedByString:@"-"] lastObject];
    return last.lowercaseString;
}

#pragma mark - Per-label busy fusion

- (BOOL)labelIsBusy:(NSString *)label
        projectDirs:(NSArray<NSString *> *)projectDirs
                now:(NSTimeInterval)now
               info:(NSDictionary **)info {
    NSMutableArray<NSString *> *sessionIDs = [NSMutableArray array];
    BOOL sideHot = NO;
    NSArray<NSDictionary *> *candidates =
        [self transcriptCandidatesForProjectDirs:projectDirs
                                         now:now
                                  sessionIDs:sessionIDs
                                     sideHot:&sideHot];

    __block BOOL anyGrowing = NO;
    __block NSDictionary *newest = nil;
    __block MLCursorTail *newestTail = nil;
    __block NSTimeInterval newestAge = INFINITY;
    __block BOOL newestOpenTurn = NO;

    for (NSDictionary *cand in candidates) {
        NSString *path = cand[@"path"];
        int64_t size = [cand[@"size"] longLongValue];
        NSTimeInterval mtime = [cand[@"mtime"] doubleValue];
        MLCursorTail *tail = cand[@"tail"];
        NSTimeInterval age = now - mtime;
        MLCursorFileSample *prev = self.samples[path];
        BOOL delta = prev && (size > prev.size || mtime > prev.mtime);
        NSTimeInterval sampleGap = prev ? (now - prev.sampledAt) : INFINITY;
        BOOL inspectOK = ![tail.lastLineKind isEqualToString:@"error"] &&
                         ![tail.lastLineKind isEqualToString:@"missing"];
        BOOL ended = tail.sawTurnEnded;
        BOOL incomplete = tail.hasIncompleteTrailer;
        BOOL assistant = [tail.lastLineKind isEqualToString:@"assistant"];
        BOOL user = [tail.lastLineKind isEqualToString:@"user"];

        BOOL softQuietAssistant = inspectOK && !ended && !incomplete && !delta && assistant &&
                                   age > MLCursorAssistantGrace;
        BOOL recentAssistant = inspectOK && !ended && !softQuietAssistant && assistant &&
                               age <= MLCursorAssistantGrace;
        BOOL awaitingReply = inspectOK && !ended && user && age <= MLCursorUserAwaitWindow;
        BOOL sideSustainsOpen = sideHot && inspectOK && !ended && !incomplete &&
                                (user || assistant) && age <= MLCursorAgentExecWindow;
        BOOL openTurn = inspectOK && !ended &&
                        (awaitingReply || recentAssistant || incomplete || sideSustainsOpen);
        BOOL hotGrowth = inspectOK && !ended && delta && age <= MLCursorGrowingWindow;
        BOOL catchUpGrowth = inspectOK && !ended && delta && sampleGap >= MLCursorCatchUpGap &&
                             age <= MLCursorActiveTurnWindow;
        BOOL postEndedGrowth = ended &&
                               (incomplete ||
                                (delta && prev && prev.sizeAtTurnEnded >= 0 &&
                                 size > prev.sizeAtTurnEnded &&
                                 age <= MLCursorGrowingWindow));
        BOOL bufferingAfterEnd = ended && incomplete;

        BOOL growing;
        if (softQuietAssistant && !sideSustainsOpen) {
            growing = NO;
        } else if (ended) {
            growing = postEndedGrowth || bufferingAfterEnd;
        } else if (!inspectOK) {
            growing = NO;
        } else {
            growing = openTurn || hotGrowth || catchUpGrowth || incomplete;
        }
        if (growing) {
            anyGrowing = YES;
        }

        int64_t nextEndedSize = -1;
        if (ended && !incomplete) {
            nextEndedSize = size;
        } else if (ended && prev && prev.sizeAtTurnEnded >= 0) {
            nextEndedSize = prev.sizeAtTurnEnded;
        }
        MLCursorFileSample *sample = [[MLCursorFileSample alloc] init];
        sample.size = size;
        sample.mtime = mtime;
        sample.sampledAt = now;
        sample.sizeAtTurnEnded = nextEndedSize;
        sample.tail = tail;
        self.samples[path] = sample;

        if (!newest || mtime > [newest[@"mtime"] doubleValue]) {
            newest = cand;
            newestTail = tail;
            newestAge = age;
            newestOpenTurn = openTurn;
        }
    }

    BOOL hasAgentExec =
        [self.rolesByLabel[label] containsObject:@"agent-exec"];
    BOOL agentExecSupport = NO;
    if (hasAgentExec && newest && newestTail) {
        BOOL newestEnded = newestTail.sawTurnEnded && !newestTail.hasIncompleteTrailer;
        if (!newestEnded) {
            if ([newestTail.lastLineKind isEqualToString:@"user"]) {
                agentExecSupport = newestAge <= MLCursorUserAwaitWindow;
            } else if ([newestTail.lastLineKind isEqualToString:@"assistant"]) {
                agentExecSupport = newestAge <= MLCursorAgentExecWindow;
            } else {
                agentExecSupport = newestOpenTurn && newestAge <= MLCursorAgentExecWindow;
            }
        }
    }

    BOOL emptyWarmup = (candidates.count == 0 && sideHot);
    BOOL busy = anyGrowing || agentExecSupport || emptyWarmup;
    if (info) {
        NSString *reason = anyGrowing ? @"transcript"
                         : (agentExecSupport ? @"agent-exec"
                                             : (emptyWarmup ? @"side-empty" : @"idle"));
        NSString *kind = newestTail.lastLineKind ?: @"none";
        double age = isfinite(newestAge) ? newestAge : -1.0;
        NSMutableDictionary *dict = [@{
            @"reason" : reason,
            @"kind" : kind,
            @"age" : @(age),
            @"side" : @(sideHot),
            @"candidates" : @(candidates.count),
        } mutableCopy];
        if (newestTail.endedStatus.length > 0) {
            dict[@"endedStatus"] = newestTail.endedStatus;
        }
        if (newestTail.endedError.length > 0) {
            dict[@"endedError"] = newestTail.endedError;
        }
        *info = dict;
    }
    return busy;
}

- (void)writeDebugSignalsWithOpen:(NSSet<NSString *> *)open
                             busy:(NSSet<NSString *> *)busy
                            infos:(NSDictionary<NSString *, NSDictionary *> *)infos {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"# %@ open=%lu busy=%lu busyWids=%lu\n",
                      [NSDate date], (unsigned long)open.count, (unsigned long)busy.count,
                      (unsigned long)self.busyWindowIDs.count];
    [out appendString:@"label\tstate\treason\tkind\tage\tside\tcandidates\troles\n"];
    NSArray<NSString *> *labels =
        [[open allObjects] sortedArrayUsingSelector:@selector(compare:)];
    if (labels.count == 0) {
        [out appendString:@"(no open Cursor workspaces)\n"];
    }
    for (NSString *label in labels) {
        NSDictionary *info = infos[label];
        NSSet<NSString *> *roles = self.rolesByLabel[label];
        NSString *roleText =
            [[[roles allObjects] sortedArrayUsingSelector:@selector(compare:)]
                componentsJoinedByString:@"+"];
        [out appendFormat:@"%@\t%@\t%@\t%@\t%.0fs\t%d\t%lu\t%@\n",
                          label,
                          [busy containsObject:label] ? @"busy" : @"idle",
                          info[@"reason"] ?: @"-",
                          info[@"kind"] ?: @"none",
                          [info[@"age"] doubleValue],
                          [info[@"side"] boolValue] ? 1 : 0,
                          (unsigned long)[info[@"candidates"] unsignedIntegerValue],
                          roleText.length ? roleText : @"-"];
    }
    if (self.windowIDLabels.count > 0) {
        [out appendString:@"# wid\tlabel\tbusy\n"];
        NSArray<NSNumber *> *wids =
            [[self.windowIDLabels allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (NSNumber *wid in wids) {
            NSString *label = self.windowIDLabels[wid];
            [out appendFormat:@"%@\t%@\t%@\n",
                              wid, label ?: @"-",
                              [self.busyWindowIDs containsObject:wid] ? @"busy" : @"idle"];
        }
    }
    [out writeToFile:@"/tmp/meolaunch-cursor-signals.txt"
          atomically:YES
            encoding:NSUTF8StringEncoding
               error:NULL];
}

#pragma mark - Window bounds → label (empty-title chip mapping)

static CGFloat MLCursorRectMatchScore(CGRect a, CGRect b) {
    /* Lower is better. Reject obviously different sizes/positions. */
    CGFloat dw = fabs(a.size.width - b.size.width);
    CGFloat dh = fabs(a.size.height - b.size.height);
    CGFloat dx = fabs(CGRectGetMidX(a) - CGRectGetMidX(b));
    CGFloat dy = fabs(CGRectGetMidY(a) - CGRectGetMidY(b));
    /* CG vs Electron uiState can differ by titlebar / screen coords. */
    if (dw > 80.0 || dh > 80.0) {
        return CGFLOAT_MAX;
    }
    if (dx > 120.0 || dy > 120.0) {
        return CGFLOAT_MAX;
    }
    return dx + dy + dw * 0.25 + dh * 0.25;
}

- (void)refreshWindowIDLabelsIfNeededAt:(NSTimeInterval)now {
    NSString *path = self.storageJSONPath;
    if (path.length == 0) {
        return;
    }
    struct stat st = {0};
    BOOL hasFile = (stat(path.fileSystemRepresentation, &st) == 0);
    BOOL changed = hasFile && st.st_mtime != self.storageJSONMtime;
    BOOL stale = (now - self.lastWindowMapAt) >= 2.0;
    if (!changed && !stale && self.lastWindowMapAt > 0) {
        return;
    }
    if (hasFile) {
        self.storageJSONMtime = st.st_mtime;
    }
    self.lastWindowMapAt = now;
    self.windowIDLabels = [self buildWindowIDLabels];
}

/**
 * 1:1 CGWindowID → folder label. Never assign the same label to two windows
 * (maximized siblings used to all inherit lastActive / shared bounds).
 */
- (NSDictionary<NSNumber *, NSString *> *)buildWindowIDLabels {
    NSArray<NSDictionary *> *folderWindows = [self windowsStateFolderEntries];
    if (folderWindows.count == 0) {
        return @{};
    }

    /* One rect per label — prefer lastActive entry when duplicates exist. */
    NSMutableDictionary<NSString *, NSDictionary *> *entryByLabel =
        [NSMutableDictionary dictionary];
    for (NSDictionary *entry in folderWindows) {
        NSString *label = entry[@"label"];
        NSValue *rectVal = entry[@"rect"];
        if (label.length == 0 || !rectVal) {
            continue;
        }
        CGRect rect = rectVal.rectValue;
        if (rect.size.width < 200.0 || rect.size.height < 150.0) {
            continue;
        }
        NSDictionary *prev = entryByLabel[label];
        if (!prev || [entry[@"lastActive"] boolValue]) {
            entryByLabel[label] = entry;
        }
    }
    if (entryByLabel.count == 0) {
        return @{};
    }

    NSArray<NSDictionary *> *cgWindows = [self cursorCGWindows];
    if (cgWindows.count == 0) {
        return @{};
    }

    NSMutableArray<NSDictionary *> *pairs = [NSMutableArray array];
    for (NSDictionary *win in cgWindows) {
        NSNumber *wid = win[@"wid"];
        NSValue *rectVal = win[@"rect"];
        if (!wid || !rectVal) {
            continue;
        }
        CGRect cgRect = rectVal.rectValue;
        for (NSString *label in entryByLabel) {
            NSDictionary *entry = entryByLabel[label];
            CGRect folderRect = [entry[@"rect"] rectValue];
            CGFloat score = MLCursorRectMatchScore(cgRect, folderRect);
            if (score == CGFLOAT_MAX) {
                continue;
            }
            /* Prefer lastActive slightly when scores are close. */
            if ([entry[@"lastActive"] boolValue]) {
                score -= 2.0;
            }
            [pairs addObject:@{
                @"wid" : wid,
                @"label" : label,
                @"score" : @(score),
            }];
        }
    }

    [pairs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double sa = [a[@"score"] doubleValue];
        double sb = [b[@"score"] doubleValue];
        if (sa < sb) {
            return NSOrderedAscending;
        }
        if (sa > sb) {
            return NSOrderedDescending;
        }
        return NSOrderedSame;
    }];

    NSMutableDictionary<NSNumber *, NSString *> *out = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *usedLabels = [NSMutableSet set];
    NSMutableSet<NSNumber *> *usedWids = [NSMutableSet set];
    for (NSDictionary *pair in pairs) {
        NSNumber *wid = pair[@"wid"];
        NSString *label = pair[@"label"];
        if ([usedWids containsObject:wid] || [usedLabels containsObject:label]) {
            continue;
        }
        out[wid] = label;
        [usedWids addObject:wid];
        [usedLabels addObject:label];
    }
    return out;
}

- (NSArray<NSDictionary *> *)windowsStateFolderEntries {
    NSString *path = self.storageJSONPath;
    if (path.length == 0) {
        return @[];
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) {
        return @[];
    }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    NSDictionary *windowsState = [(NSDictionary *)obj objectForKey:@"windowsState"];
    if (![windowsState isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    void (^appendEntry)(NSDictionary *, BOOL) = ^(NSDictionary *win, BOOL lastActive) {
        if (![win isKindOfClass:[NSDictionary class]]) {
            return;
        }
        NSString *folder = win[@"folder"];
        if (![folder isKindOfClass:[NSString class]]) {
            return;
        }
        NSString *label = [self labelFromWorkspacePath:folder];
        NSDictionary *ui = win[@"uiState"];
        if (label.length == 0 || ![ui isKindOfClass:[NSDictionary class]]) {
            return;
        }
        CGFloat x = [ui[@"x"] respondsToSelector:@selector(doubleValue)] ? [ui[@"x"] doubleValue] : NAN;
        CGFloat y = [ui[@"y"] respondsToSelector:@selector(doubleValue)] ? [ui[@"y"] doubleValue] : NAN;
        CGFloat w = [ui[@"width"] respondsToSelector:@selector(doubleValue)] ? [ui[@"width"] doubleValue] : NAN;
        CGFloat h = [ui[@"height"] respondsToSelector:@selector(doubleValue)] ? [ui[@"height"] doubleValue] : NAN;
        if (isnan(x) || isnan(y) || isnan(w) || isnan(h) || w < 200.0 || h < 150.0) {
            return;
        }
        CGRect rect = CGRectMake(x, y, w, h);
        [out addObject:@{
            @"label" : label,
            @"rect" : [NSValue valueWithRect:NSRectFromCGRect(rect)],
            @"lastActive" : @(lastActive),
        }];
    };
    id opened = windowsState[@"openedWindows"];
    if ([opened isKindOfClass:[NSArray class]]) {
        for (id win in (NSArray *)opened) {
            appendEntry(win, NO);
        }
    }
    id last = windowsState[@"lastActiveWindow"];
    if ([last isKindOfClass:[NSDictionary class]]) {
        appendEntry((NSDictionary *)last, YES);
    }
    return out;
}

- (NSArray<NSDictionary *> *)cursorCGWindows {
    NSArray<NSRunningApplication *> *apps =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:MLCursorBundleIdentifier];
    if (apps.count == 0) {
        return @[];
    }
    NSMutableSet<NSNumber *> *pids = [NSMutableSet set];
    for (NSRunningApplication *app in apps) {
        [pids addObject:@(app.processIdentifier)];
    }
    CFArrayRef info = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,
                                                   kCGNullWindowID);
    if (!info) {
        return @[];
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    CFIndex count = CFArrayGetCount(info);
    for (CFIndex i = 0; i < count; i++) {
        CFDictionaryRef dict = (CFDictionaryRef)CFArrayGetValueAtIndex(info, i);
        CFNumberRef pidRef = CFDictionaryGetValue(dict, kCGWindowOwnerPID);
        int pid = 0;
        if (!pidRef || !CFNumberGetValue(pidRef, kCFNumberIntType, &pid) ||
            ![pids containsObject:@(pid)]) {
            continue;
        }
        CFNumberRef layerRef = CFDictionaryGetValue(dict, kCGWindowLayer);
        int layer = 0;
        if (layerRef) {
            CFNumberGetValue(layerRef, kCFNumberIntType, &layer);
        }
        if (layer != 0) {
            continue;
        }
        CFDictionaryRef boundsDict = CFDictionaryGetValue(dict, kCGWindowBounds);
        CGRect rect = CGRectZero;
        if (!boundsDict || !CGRectMakeWithDictionaryRepresentation(boundsDict, &rect)) {
            continue;
        }
        if (rect.size.width < 200.0 || rect.size.height < 150.0) {
            continue;
        }
        CFNumberRef widRef = CFDictionaryGetValue(dict, kCGWindowNumber);
        CGWindowID wid = 0;
        if (!widRef || !CFNumberGetValue(widRef, kCFNumberIntType, (int *)&wid) || wid == 0) {
            continue;
        }
        [out addObject:@{
            @"wid" : @(wid),
            @"rect" : [NSValue valueWithRect:NSRectFromCGRect(rect)],
        }];
    }
    CFRelease(info);
    return out;
}

#pragma mark - Composer DB (primary signal)

- (NSString *)labelFromWorkspacePath:(NSString *)path {
    if (path.length == 0) {
        return nil;
    }
    NSString *normalized = path;
    if ([normalized hasPrefix:@"file://"]) {
        NSURL *url = [NSURL URLWithString:normalized];
        if (url.path.length > 0) {
            normalized = url.path;
        } else {
            normalized = [normalized substringFromIndex:@"file://".length];
        }
    }
    NSString *trimmed =
        [normalized stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@"/"]];
    NSString *last = trimmed.lastPathComponent.lowercaseString;
    return last.length > 0 ? last : nil;
}

/**
 * Cursor 3.30+ NAL often clears composerData.workspaceIdentifier. Resolve the
 * project label via composerHeaders.workspaceId → workspaceMetadata / workspace.json.
 * Legacy path extract still wins when present.
 */
- (NSString *)labelForComposerWorkspacePath:(NSString *)pathText
                                workspaceId:(NSString *)workspaceId
                                labelsById:(NSDictionary<NSString *, NSString *> *)labelsById {
    NSString *label = [self labelFromWorkspacePath:pathText];
    if (label.length > 0) {
        return label;
    }
    if (workspaceId.length == 0 ||
        [workspaceId isEqualToString:@"empty-window"] ||
        [workspaceId isEqualToString:@"no-workspace"]) {
        return nil;
    }
    NSString *mapped = labelsById[workspaceId];
    if (mapped.length > 0) {
        return mapped;
    }
    /* Late-created workspaces may be missing from ItemTable metadata. */
    if (self.workspaceStorageRoot.length == 0) {
        return nil;
    }
    NSString *jsonPath =
        [[self.workspaceStorageRoot stringByAppendingPathComponent:workspaceId]
            stringByAppendingPathComponent:@"workspace.json"];
    NSData *data = [NSData dataWithContentsOfFile:jsonPath];
    if (data.length == 0) {
        return nil;
    }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *dict = (NSDictionary *)obj;
    NSString *folder = nil;
    id folderValue = dict[@"folder"];
    if ([folderValue isKindOfClass:[NSString class]]) {
        folder = folderValue;
    } else {
        id ws = dict[@"workspace"];
        if ([ws isKindOfClass:[NSString class]]) {
            folder = ws;
        }
    }
    return [self labelFromWorkspacePath:folder];
}

- (NSDictionary<NSString *, NSString *> *)workspaceLabelsByIdFromDatabase:(sqlite3 *)db {
    if (!db) {
        return @{};
    }
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    const char *sql =
        "SELECT value FROM ItemTable WHERE key = 'workspaceMetadata.entries' LIMIT 1";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *text = sqlite3_column_text(stmt, 0);
            const void *blob = sqlite3_column_blob(stmt, 0);
            int blobLen = sqlite3_column_bytes(stmt, 0);
            NSData *data = nil;
            if (text && blobLen > 0) {
                data = [NSData dataWithBytes:text length:(NSUInteger)blobLen];
            } else if (blob && blobLen > 0) {
                data = [NSData dataWithBytes:blob length:(NSUInteger)blobLen];
            }
            if (data.length > 0) {
                id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                NSArray *entries = nil;
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    id raw = [(NSDictionary *)obj objectForKey:@"entries"];
                    if ([raw isKindOfClass:[NSArray class]]) {
                        entries = raw;
                    }
                } else if ([obj isKindOfClass:[NSArray class]]) {
                    entries = (NSArray *)obj;
                }
                for (id entry in entries ?: @[]) {
                    if (![entry isKindOfClass:[NSDictionary class]]) {
                        continue;
                    }
                    NSDictionary *dict = (NSDictionary *)entry;
                    NSString *wid = dict[@"workspaceId"];
                    if (![wid isKindOfClass:[NSString class]] || wid.length == 0) {
                        continue;
                    }
                    NSString *folder = nil;
                    id folderUri = dict[@"folderUri"];
                    if ([folderUri isKindOfClass:[NSString class]]) {
                        folder = folderUri;
                    }
                    if (folder.length == 0) {
                        id display = dict[@"displayPath"];
                        if ([display isKindOfClass:[NSString class]]) {
                            folder = display;
                        }
                    }
                    if (folder.length == 0) {
                        id paths = dict[@"paths"];
                        if ([paths isKindOfClass:[NSArray class]] &&
                            [(NSArray *)paths count] > 0) {
                            id first = [(NSArray *)paths firstObject];
                            if ([first isKindOfClass:[NSDictionary class]]) {
                                id uri = first[@"uri"];
                                if ([uri isKindOfClass:[NSDictionary class]]) {
                                    id p = uri[@"path"] ?: uri[@"fsPath"];
                                    if ([p isKindOfClass:[NSString class]]) {
                                        folder = p;
                                    }
                                }
                                if (folder.length == 0) {
                                    id dp = first[@"displayPath"];
                                    if ([dp isKindOfClass:[NSString class]]) {
                                        folder = dp;
                                    }
                                }
                            }
                        }
                    }
                    NSString *label = [self labelFromWorkspacePath:folder];
                    if (label.length > 0) {
                        out[wid] = label;
                    }
                }
            }
        }
        sqlite3_finalize(stmt);
    }
    return out;
}

- (BOOL)jsonArrayLooksNonEmpty:(NSString *)text {
    if (text.length < 3) {
        return NO;
    }
    NSString *trimmed =
        [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([trimmed isEqualToString:@"[]"] || [trimmed isEqualToString:@"null"]) {
        return NO;
    }
    return [trimmed hasPrefix:@"["];
}

- (NSSet<NSString *> *)refreshComposerBusyAt:(NSTimeInterval)now {
    NSString *dbPath = self.globalStateDB;
    if (dbPath.length == 0) {
        return [NSSet set];
    }
    struct stat st = {0};
    struct stat walSt = {0};
    BOOL hasDB = (stat(dbPath.fileSystemRepresentation, &st) == 0);
    NSString *walPath = [dbPath stringByAppendingString:@"-wal"];
    BOOL hasWal = (stat(walPath.fileSystemRepresentation, &walSt) == 0);
    if (!hasDB) {
        self.composerBusyLabels = [NSSet set];
        self.workspaceLabelsById = @{};
        [self.composerInfos removeAllObjects];
        return [NSSet set];
    }

    BOOL changed = (st.st_mtime != self.composerDBMtime || st.st_size != self.composerDBSize);
    if (hasWal) {
        changed = changed || (walSt.st_mtime != self.composerWalMtime ||
                              walSt.st_size != self.composerWalSize);
    } else if (self.composerWalMtime != 0 || self.composerWalSize != 0) {
        changed = YES;
    }
    BOOL stale = (now - self.lastComposerRead) >= 2.0;
    if (changed || stale || self.lastComposerRead <= 0) {
        self.composerDBMtime = st.st_mtime;
        self.composerDBSize = st.st_size;
        self.composerWalMtime = hasWal ? walSt.st_mtime : 0;
        self.composerWalSize = hasWal ? walSt.st_size : 0;
        self.lastComposerRead = now;
        [self loadComposerBusyFromDatabaseAtPath:dbPath now:now];
    }

    NSMutableSet<NSString *> *busy = [NSMutableSet set];
    for (NSString *label in self.composerBusyLabels) {
        [busy addObject:label];
        self.composerBusyUntil[label] = @(now + MLCursorComposerHangover);
    }
    return busy;
}

- (void)loadComposerBusyFromDatabaseAtPath:(NSString *)dbPath now:(NSTimeInterval)now {
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(dbPath.fileSystemRepresentation, &db,
                        SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, NULL) != SQLITE_OK) {
        if (db) {
            sqlite3_close(db);
        }
        return;
    }
    sqlite3_busy_timeout(db, 80);

    NSDictionary<NSString *, NSString *> *labelsById =
        [self workspaceLabelsByIdFromDatabase:db];
    self.workspaceLabelsById = labelsById;

    /*
     * LEFT JOIN composerHeaders: Cursor 3.30+ NAL leaves workspaceIdentifier
     * empty on composerData; workspaceId still maps the open folder.
     */
    const char *sql =
        "SELECT c.key,"
        " json_extract(c.value,'$.status'),"
        " json_extract(c.value,'$.unfinishedRunAt'),"
        " json_extract(c.value,'$.chatGenerationUUID'),"
        " json_extract(c.value,'$.isContinuationInProgress'),"
        " json_extract(c.value,'$.lastUpdatedAt'),"
        " json_extract(c.value,'$.conversationCheckpointLastUpdatedAt'),"
        " json_extract(c.value,'$.workspaceIdentifier.uri.path'),"
        " json_extract(c.value,'$.workspaceIdentifier.uri.fsPath'),"
        " json_extract(c.value,'$.generatingBubbleIds'),"
        " json_extract(c.value,'$.composerId'),"
        " h.workspaceId"
        " FROM cursorDiskKV c"
        " LEFT JOIN composerHeaders h"
        "   ON h.composerId = coalesce(json_extract(c.value,'$.composerId'), substr(c.key, 14))"
        " WHERE c.key LIKE 'composerData:%'";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        /* Older Cursor DBs without composerHeaders: fall back to KV-only. */
        const char *legacySql =
            "SELECT key,"
            " json_extract(value,'$.status'),"
            " json_extract(value,'$.unfinishedRunAt'),"
            " json_extract(value,'$.chatGenerationUUID'),"
            " json_extract(value,'$.isContinuationInProgress'),"
            " json_extract(value,'$.lastUpdatedAt'),"
            " json_extract(value,'$.conversationCheckpointLastUpdatedAt'),"
            " json_extract(value,'$.workspaceIdentifier.uri.path'),"
            " json_extract(value,'$.workspaceIdentifier.uri.fsPath'),"
            " json_extract(value,'$.generatingBubbleIds'),"
            " json_extract(value,'$.composerId'),"
            " NULL"
            " FROM cursorDiskKV WHERE key LIKE 'composerData:%'";
        if (sqlite3_prepare_v2(db, legacySql, -1, &stmt, NULL) != SQLITE_OK) {
            sqlite3_close(db);
            return;
        }
    }

    NSMutableSet<NSString *> *busy = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSDictionary *> *infos = [NSMutableDictionary dictionary];
    NSTimeInterval nowMs = now * 1000.0;
    NSTimeInterval activeMs = MLCursorComposerActiveWindow * 1000.0;

    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *statusC = sqlite3_column_text(stmt, 1);
        double unfinished = sqlite3_column_type(stmt, 2) == SQLITE_NULL
                                ? NAN
                                : sqlite3_column_double(stmt, 2);
        const unsigned char *chatGenC = sqlite3_column_text(stmt, 3);
        int cont = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? 0
                                                              : sqlite3_column_int(stmt, 4);
        double last = sqlite3_column_type(stmt, 5) == SQLITE_NULL
                          ? NAN
                          : sqlite3_column_double(stmt, 5);
        double ckpt = sqlite3_column_type(stmt, 6) == SQLITE_NULL
                          ? NAN
                          : sqlite3_column_double(stmt, 6);
        const unsigned char *pathC = sqlite3_column_text(stmt, 7);
        const unsigned char *fsPathC = sqlite3_column_text(stmt, 8);
        const unsigned char *gensC = sqlite3_column_text(stmt, 9);
        const unsigned char *workspaceIdC = sqlite3_column_text(stmt, 11);

        NSString *pathText = pathC ? [NSString stringWithUTF8String:(const char *)pathC] : nil;
        if (pathText.length == 0 && fsPathC) {
            pathText = [NSString stringWithUTF8String:(const char *)fsPathC];
        }
        NSString *workspaceId =
            workspaceIdC ? [NSString stringWithUTF8String:(const char *)workspaceIdC] : nil;
        NSString *label = [self labelForComposerWorkspacePath:pathText
                                                  workspaceId:workspaceId
                                                  labelsById:labelsById];
        if (label.length == 0) {
            continue;
        }

        NSString *status = statusC ? [NSString stringWithUTF8String:(const char *)statusC] : @"";
        NSString *chatGen = chatGenC ? [NSString stringWithUTF8String:(const char *)chatGenC] : nil;
        NSString *gens = gensC ? [NSString stringWithUTF8String:(const char *)gensC] : nil;

        BOOL hasGens = [self jsonArrayLooksNonEmpty:gens];
        BOOL hasUnfinished = !isnan(unfinished);
        BOOL hasChatGen = chatGen.length > 0;
        /* Activity clock: checkpoint / lastUpdated only. unfinishedRunAt is a
           sticky start marker and must not keep Busy alive by itself. */
        double activity = NAN;
        if (!isnan(ckpt)) {
            activity = ckpt;
        }
        if (!isnan(last) && (isnan(activity) || last > activity)) {
            activity = last;
        }
        BOOL freshActivity = !isnan(activity) && (nowMs - activity) <= activeMs &&
                             (nowMs - activity) >= -5000.0;

        /*
         * Unified Agent UI often leaves status as "aborted" and unfinishedRunAt
         * set after a turn. Require a fresh checkpoint/lastUpdated, or explicit
         * generating / continuation flags.
         */
        BOOL terminalCompleted = [status isEqualToString:@"completed"];
        BOOL terminalNone = [status isEqualToString:@"none"] || status.length == 0;
        BOOL composerBusy = NO;
        if (!terminalCompleted) {
            if (hasGens || cont != 0) {
                composerBusy = YES;
            } else if (hasUnfinished && freshActivity) {
                composerBusy = YES;
            } else if (hasChatGen && freshActivity && !terminalNone &&
                       !isnan(ckpt) && !isnan(last) && ckpt > last + 250.0) {
                /* First seconds: checkpoint advances before unfinished sticks. */
                composerBusy = YES;
            }
        }

        double age = !isnan(activity) ? (nowMs - activity) / 1000.0 : -1.0;
        if (composerBusy) {
            [busy addObject:label];
            NSString *reason = hasGens ? @"composer-generating"
                                       : (hasUnfinished ? @"composer-unfinished"
                                                        : @"composer-generation");
            NSDictionary *prev = infos[label];
            BOOL replace = !prev || [prev[@"reason"] isEqualToString:@"idle"] ||
                           [prev[@"age"] doubleValue] > age;
            if (replace) {
                infos[label] = @{
                    @"reason" : reason,
                    @"kind" : status.length ? status : @"none",
                    @"age" : @(age),
                    @"side" : @0,
                    @"candidates" : @1,
                };
            }
        } else if (!infos[label] && ![busy containsObject:label]) {
            infos[label] = @{
                @"reason" : @"idle",
                @"kind" : status.length ? status : @"none",
                @"age" : @(age),
                @"side" : @0,
                @"candidates" : @1,
            };
        }
    }
    sqlite3_finalize(stmt);

    /*
     * Tool-loading bubbles catch the first seconds of a turn (and long tool
     * calls). Skip the extra query when composerData already marked Busy — it
     * is the common path and avoids scanning a multi-GB KV table every tick.
     */
    if (busy.count == 0) {
        NSDictionary<NSString *, NSString *> *loadingLabels =
            [self labelsForLoadingToolBubblesInDatabase:db limit:40];
        for (NSString *label in loadingLabels) {
            [busy addObject:label];
            NSMutableDictionary *info =
                [NSMutableDictionary dictionaryWithDictionary:infos[label] ?: @{}];
            info[@"reason"] = @"composer-tool-loading";
            info[@"kind"] = loadingLabels[label] ?: @"loading";
            info[@"side"] = @1;
            infos[label] = info;
        }
    }

    sqlite3_close(db);
    self.composerBusyLabels = busy;
    self.composerInfos = infos;
}

- (NSTimeInterval)ageOfISO8601Timestamp:(NSString *)text now:(NSTimeInterval)now {
    if (text.length < 20) {
        return INFINITY;
    }
    static NSISO8601DateFormatter *fractional = nil;
    static NSISO8601DateFormatter *plain = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fractional = [[NSISO8601DateFormatter alloc] init];
        fractional.formatOptions =
            NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
        plain = [[NSISO8601DateFormatter alloc] init];
        plain.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    NSDate *date = [fractional dateFromString:text] ?: [plain dateFromString:text];
    if (!date) {
        return INFINITY;
    }
    return now - date.timeIntervalSince1970;
}

- (NSDictionary<NSString *, NSString *> *)labelsForLoadingToolBubblesInDatabase:(sqlite3 *)db
                                                                         limit:(int)limit {
    if (!db) {
        return @{};
    }
    /*
     * Bounded scan of tool bubbles still reporting status=loading. Cursor leaves
     * stale "loading" rows for days — require a fresh createdAt, and skip
     * composers that already completed.
     */
    const char *sql =
        "SELECT key,"
        " json_extract(value,'$.createdAt'),"
        " json_extract(value,'$.toolFormerData.status')"
        " FROM cursorDiskKV"
        " WHERE key LIKE 'bubbleId:%'"
        "   AND key LIKE '%/t:%'"
        "   AND value LIKE '%\"status\":\"loading\"%'"
        " LIMIT ?";
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        return @{};
    }
    sqlite3_bind_int(stmt, 1, limit > 0 ? limit : 40);

    NSTimeInterval now = MLCursorNow();
    NSMutableSet<NSString *> *composerIds = [NSMutableSet set];
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *keyC = sqlite3_column_text(stmt, 0);
        const unsigned char *createdC = sqlite3_column_text(stmt, 1);
        const unsigned char *statusC = sqlite3_column_text(stmt, 2);
        if (!keyC) {
            continue;
        }
        if (statusC) {
            NSString *toolStatus = [NSString stringWithUTF8String:(const char *)statusC];
            if (toolStatus.length > 0 && ![toolStatus isEqualToString:@"loading"]) {
                continue;
            }
        }
        NSString *created =
            createdC ? [NSString stringWithUTF8String:(const char *)createdC] : nil;
        if ([self ageOfISO8601Timestamp:created now:now] > MLCursorComposerLoadingMaxAge) {
            continue;
        }
        NSString *key = [NSString stringWithUTF8String:(const char *)keyC];
        /* bubbleId:<composerId>:<bubble...> */
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@":"];
        if (parts.count >= 3 && parts[1].length > 0) {
            [composerIds addObject:parts[1]];
        }
    }
    sqlite3_finalize(stmt);
    if (composerIds.count == 0) {
        return @{};
    }

    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, NSString *> *labelsById =
        self.workspaceLabelsById.count > 0 ? self.workspaceLabelsById
                                           : [self workspaceLabelsByIdFromDatabase:db];
    const char *mapSql =
        "SELECT json_extract(c.value,'$.status'),"
        " coalesce(json_extract(c.value,'$.workspaceIdentifier.uri.path'),"
        "          json_extract(c.value,'$.workspaceIdentifier.uri.fsPath')),"
        " json_extract(c.value,'$.unfinishedRunAt'),"
        " json_extract(c.value,'$.conversationCheckpointLastUpdatedAt'),"
        " json_extract(c.value,'$.lastUpdatedAt'),"
        " h.workspaceId"
        " FROM cursorDiskKV c"
        " LEFT JOIN composerHeaders h ON h.composerId = ?"
        " WHERE c.key = ?";
    sqlite3_stmt *mapStmt = NULL;
    BOOL joined = (sqlite3_prepare_v2(db, mapSql, -1, &mapStmt, NULL) == SQLITE_OK);
    if (!joined) {
        const char *legacyMapSql =
            "SELECT json_extract(value,'$.status'),"
            " coalesce(json_extract(value,'$.workspaceIdentifier.uri.path'),"
            "          json_extract(value,'$.workspaceIdentifier.uri.fsPath')),"
            " json_extract(value,'$.unfinishedRunAt'),"
            " json_extract(value,'$.conversationCheckpointLastUpdatedAt'),"
            " json_extract(value,'$.lastUpdatedAt'),"
            " NULL"
            " FROM cursorDiskKV WHERE key = ?";
        if (sqlite3_prepare_v2(db, legacyMapSql, -1, &mapStmt, NULL) != SQLITE_OK) {
            return @{};
        }
    }
    NSTimeInterval nowMs = now * 1000.0;
    NSTimeInterval activeMs = MLCursorComposerActiveWindow * 1000.0;
    for (NSString *cid in composerIds) {
        NSString *key = [@"composerData:" stringByAppendingString:cid];
        sqlite3_reset(mapStmt);
        sqlite3_clear_bindings(mapStmt);
        if (joined) {
            sqlite3_bind_text(mapStmt, 1, cid.UTF8String, -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(mapStmt, 2, key.UTF8String, -1, SQLITE_TRANSIENT);
        } else {
            sqlite3_bind_text(mapStmt, 1, key.UTF8String, -1, SQLITE_TRANSIENT);
        }
        if (sqlite3_step(mapStmt) != SQLITE_ROW) {
            continue;
        }
        const unsigned char *statusC = sqlite3_column_text(mapStmt, 0);
        const unsigned char *pathC = sqlite3_column_text(mapStmt, 1);
        const unsigned char *workspaceIdC = sqlite3_column_text(mapStmt, 5);
        NSString *composerStatus =
            statusC ? [NSString stringWithUTF8String:(const char *)statusC] : @"";
        if ([composerStatus isEqualToString:@"completed"]) {
            continue;
        }
        /* Prefer composers that still look mid-turn; avoid abandoned aborted rows. */
        BOOL hasUnfinished = sqlite3_column_type(mapStmt, 2) != SQLITE_NULL;
        double ckpt = sqlite3_column_type(mapStmt, 3) == SQLITE_NULL
                          ? NAN
                          : sqlite3_column_double(mapStmt, 3);
        double last = sqlite3_column_type(mapStmt, 4) == SQLITE_NULL
                          ? NAN
                          : sqlite3_column_double(mapStmt, 4);
        double activity = NAN;
        if (!isnan(ckpt)) {
            activity = ckpt;
        }
        if (!isnan(last) && (isnan(activity) || last > activity)) {
            activity = last;
        }
        BOOL fresh = !isnan(activity) && (nowMs - activity) <= activeMs;
        if (!hasUnfinished && !fresh) {
            continue;
        }
        NSString *pathText =
            pathC ? [NSString stringWithUTF8String:(const char *)pathC] : nil;
        NSString *workspaceId =
            workspaceIdC ? [NSString stringWithUTF8String:(const char *)workspaceIdC] : nil;
        NSString *label = [self labelForComposerWorkspacePath:pathText
                                                  workspaceId:workspaceId
                                                  labelsById:labelsById];
        if (label.length > 0) {
            out[label] = @"loading";
        }
    }
    sqlite3_finalize(mapStmt);
    return out;
}

#pragma mark - Transcript / side-channel scan

- (NSArray<NSDictionary *> *)transcriptCandidatesForProjectDirs:(NSArray<NSString *> *)projectDirs
                                                             now:(NSTimeInterval)now
                                                      sessionIDs:(NSMutableArray<NSString *> *)sessionIDs
                                                         sideHot:(BOOL *)sideHot {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *projectDir in projectDirs) {
        if ([self agentToolsHotForProjectDir:projectDir now:now]) {
            *sideHot = YES;
        }
        if ([self terminalHotForProjectDir:projectDir now:now]) {
            *sideHot = YES;
        }

        NSString *transcriptsDir =
            [projectDir stringByAppendingPathComponent:@"agent-transcripts"];
        NSArray<NSString *> *sessionDirs =
            [fm contentsOfDirectoryAtPath:transcriptsDir error:NULL];
        NSMutableArray<NSDictionary *> *sessions = [NSMutableArray array];
        for (NSString *sid in sessionDirs ?: @[]) {
            if ([sid hasPrefix:@"."]) {
                continue;
            }
            NSString *sessionDir = [transcriptsDir stringByAppendingPathComponent:sid];
            int64_t dirSize = 0;
            NSTimeInterval dirMtime = 0;
            if (!MLCursorReadStat(sessionDir, &dirSize, &dirMtime)) {
                continue;
            }
            [sessions addObject:@{
                @"sid" : sid,
                @"dir" : sessionDir,
                @"mtime" : @(dirMtime),
            }];
        }
        [sessions sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            double am = [a[@"mtime"] doubleValue];
            double bm = [b[@"mtime"] doubleValue];
            if (am == bm) {
                return NSOrderedSame;
            }
            return am > bm ? NSOrderedAscending : NSOrderedDescending;
        }];
        NSUInteger sessionCount = MIN(sessions.count, MLCursorSessionDirLimit);
        for (NSUInteger i = 0; i < sessionCount; i++) {
            NSDictionary *sess = sessions[i];
            NSString *sid = sess[@"sid"];
            NSString *sessionDir = sess[@"dir"];
            NSTimeInterval sessionMtime = [sess[@"mtime"] doubleValue];
            [sessionIDs addObject:sid];

            NSString *parentPath =
                [sessionDir stringByAppendingPathComponent:
                    [sid stringByAppendingPathExtension:@"jsonl"]];
            int64_t parentSize = 0;
            NSTimeInterval parentMtime = 0;
            BOOL hasParent = MLCursorReadStat(parentPath, &parentSize, &parentMtime);
            if (!hasParent) {
                if ([self parentlessSessionHot:sessionDir
                                            sid:sid
                                           now:now]) {
                    *sideHot = YES;
                }
            } else {
                MLCursorTail *tail = [self tailForPath:parentPath
                                                  size:parentSize
                                                 mtime:parentMtime];
                [out addObject:@{
                    @"path" : parentPath,
                    @"size" : @(parentSize),
                    @"mtime" : @(parentMtime),
                    @"tail" : tail,
                    @"session" : sid,
                }];
            }

            /* Subagent transcripts are Busy-only inputs, never their own chip. */
            if (now - sessionMtime <= 60.0 * 60.0) {
                NSString *subagentsDir =
                    [sessionDir stringByAppendingPathComponent:@"subagents"];
                NSArray<NSString *> *subFiles =
                    [fm contentsOfDirectoryAtPath:subagentsDir error:NULL];
                for (NSString *sub in subFiles ?: @[]) {
                    if (![[sub pathExtension].lowercaseString isEqualToString:@"jsonl"]) {
                        continue;
                    }
                    NSString *subPath = [subagentsDir stringByAppendingPathComponent:sub];
                    int64_t subSize = 0;
                    NSTimeInterval subMtime = 0;
                    if (!MLCursorReadStat(subPath, &subSize, &subMtime)) {
                        continue;
                    }
                    MLCursorTail *subTail = [self tailForPath:subPath
                                                         size:subSize
                                                        mtime:subMtime];
                    [out addObject:@{
                        @"path" : subPath,
                        @"size" : @(subSize),
                        @"mtime" : @(subMtime),
                        @"tail" : subTail,
                        @"session" : sid,
                    }];
                }
            }

            if (hasParent && [self agentStoreHotForSessionID:sid
                                                  parentPath:parentPath
                                                         now:now]) {
                *sideHot = YES;
            }
        }
    }

    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double am = [a[@"mtime"] doubleValue];
        double bm = [b[@"mtime"] doubleValue];
        if (am == bm) {
            return NSOrderedSame;
        }
        return am > bm ? NSOrderedAscending : NSOrderedDescending;
    }];
    if (out.count > MLCursorCandidateLimit) {
        return [out subarrayWithRange:NSMakeRange(0, MLCursorCandidateLimit)];
    }
    return out;
}

- (BOOL)agentToolsHotForProjectDir:(NSString *)projectDir now:(NSTimeInterval)now {
    NSString *dir = [projectDir stringByAppendingPathComponent:@"agent-tools"];
    NSArray<NSString *> *names =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    for (NSString *name in names ?: @[]) {
        if ([name hasPrefix:@"."]) {
            continue;
        }
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSTimeInterval mtime = 0;
        if (MLCursorReadStat(path, NULL, &mtime) && (now - mtime) <= MLCursorSideWindow) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)terminalHotForProjectDir:(NSString *)projectDir now:(NSTimeInterval)now {
    NSString *dir = [projectDir stringByAppendingPathComponent:@"terminals"];
    NSArray<NSString *> *names =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    for (NSString *name in names ?: @[]) {
        if (![[name pathExtension].lowercaseString isEqualToString:@"txt"]) {
            continue;
        }
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSTimeInterval mtime = 0;
        if (!MLCursorReadStat(path, NULL, &mtime)) {
            continue;
        }
        NSTimeInterval age = now - mtime;
        if (age > MLCursorTerminalWindow) {
            continue;
        }
        if ([self terminalLooksRunningAtPath:path mtimeAge:age now:now]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)terminalLooksRunningAtPath:(NSString *)path
                         mtimeAge:(NSTimeInterval)mtimeAge
                              now:(NSTimeInterval)now {
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fh) {
        return NO;
    }
    NSData *head = [fh readDataOfLength:1024];
    [fh closeFile];
    NSString *text = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
    if (text.length == 0 || ![text hasPrefix:@"---"]) {
        return NO;
    }
    NSRange bodyRange = NSMakeRange(3, text.length - 3);
    NSRange endRange = [text rangeOfString:@"\n---" options:0 range:bodyRange];
    if (endRange.location == NSNotFound) {
        return NO;
    }
    NSString *header = [text substringWithRange:
        NSMakeRange(3, endRange.location - 3)];
    BOOL hasPid = NO;
    BOOL hasExit = NO;
    NSString *status = nil;
    NSDate *startedAt = nil;
    static NSISO8601DateFormatter *iso = nil;
    static NSISO8601DateFormatter *isoBasic = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        iso = [[NSISO8601DateFormatter alloc] init];
        iso.formatOptions =
            NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
        isoBasic = [[NSISO8601DateFormatter alloc] init];
        isoBasic.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    for (NSString *line in [header componentsSeparatedByString:@"\n"]) {
        NSString *trimmed =
            [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([trimmed hasPrefix:@"pid:"]) {
            hasPid = YES;
        } else if ([trimmed hasPrefix:@"last_exit_code:"]) {
            hasExit = YES;
        } else if ([trimmed hasPrefix:@"status:"]) {
            status = [[trimmed substringFromIndex:@"status:".length]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                .lowercaseString;
        } else if ([trimmed hasPrefix:@"started_at:"]) {
            NSString *raw = [[trimmed substringFromIndex:@"started_at:".length]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            startedAt = [iso dateFromString:raw] ?: [isoBasic dateFromString:raw];
        }
    }
    if (status.length > 0) {
        if ([status isEqualToString:@"succeeded"] || [status isEqualToString:@"failed"] ||
            [status isEqualToString:@"cancelled"] || [status isEqualToString:@"canceled"]) {
            return NO;
        }
        if ([status isEqualToString:@"running"]) {
            if (startedAt) {
                NSTimeInterval startAge = now - startedAt.timeIntervalSince1970;
                if (startAge > MLCursorTerminalFreshStart &&
                    mtimeAge > MLCursorGrowingWindow) {
                    return NO;
                }
            }
            return hasPid;
        }
    }
    return hasPid && !hasExit;
}

- (BOOL)parentlessSessionHot:(NSString *)sessionDir
                         sid:(NSString *)sid
                         now:(NSTimeInterval)now {
    NSString *parent = [sessionDir stringByAppendingPathComponent:
        [sid stringByAppendingPathExtension:@"jsonl"]];
    if ([[NSFileManager defaultManager] fileExistsAtPath:parent]) {
        return NO;
    }
    int64_t size = 0;
    NSTimeInterval mtime = 0;
    if (MLCursorReadStat(sessionDir, &size, &mtime) &&
        (now - mtime) <= MLCursorParentlessWindow) {
        return YES;
    }
    NSDirectoryEnumerator<NSString *> *en =
        [[NSFileManager defaultManager] enumeratorAtPath:sessionDir];
    NSUInteger checked = 0;
    for (NSString *rel in en) {
        if (++checked > 40) {
            break;
        }
        NSString *path = [sessionDir stringByAppendingPathComponent:rel];
        NSTimeInterval fileMtime = 0;
        if (MLCursorReadStat(path, NULL, &fileMtime) &&
            (now - fileMtime) <= MLCursorParentlessWindow) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)agentStoreHotForSessionID:(NSString *)sid
                       parentPath:(NSString *)parentPath
                              now:(NSTimeInterval)now {
    NSString *wal = [self.agentStoresRoot
        stringByAppendingPathComponent:
            [sid stringByAppendingPathComponent:@".sync/index.sqlite-wal"]];
    int64_t size = 0;
    NSTimeInterval mtime = 0;
    if (!MLCursorReadStat(wal, &size, &mtime)) {
        return NO;
    }
    NSNumber *prev = self.agentStoreSizes[sid];
    BOOL grew = prev && size >= prev.longLongValue + MLCursorAgentStoreGrowth;
    self.agentStoreSizes[sid] = @(size);
    if (!grew || (now - mtime) > MLCursorAgentStoreWindow) {
        return NO;
    }
    MLCursorTail *tail = [self inspectTranscriptTailAtPath:parentPath];
    if (tail.sawTurnEnded && !tail.hasIncompleteTrailer) {
        return NO;
    }
    return YES;
}

- (MLCursorTail *)tailForPath:(NSString *)path
                         size:(int64_t)size
                        mtime:(NSTimeInterval)mtime {
    MLCursorFileSample *prev = self.samples[path];
    if (prev && prev.tail && prev.size == size && prev.mtime == mtime) {
        return prev.tail;
    }
    return [self inspectTranscriptTailAtPath:path];
}

#pragma mark - Transcript tail

- (MLCursorTail *)inspectTranscriptTailAtPath:(NSString *)path {
    MLCursorTail *result = [[MLCursorTail alloc] init];
    result.lastLineKind = @"error";
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fh) {
        result.lastLineKind = @"missing";
        return result;
    }
    unsigned long long size = [fh seekToEndOfFile];
    if (size == 0) {
        [fh closeFile];
        result.lastLineKind = @"empty";
        return result;
    }
    NSUInteger readLen = MIN(size, (unsigned long long)MLCursorTailBytes);
    BOOL tailTruncated = (size > (unsigned long long)readLen);
    [fh seekToFileOffset:size - readLen];
    NSData *data = [fh readDataOfLength:(NSUInteger)readLen];
    [fh closeFile];
    if (data.length == 0) {
        return result;
    }

    const uint8_t *bytes = data.bytes;
    NSUInteger n = data.length;
    NSInteger last = (NSInteger)n - 1;
    while (last >= 0 && MLCursorIsASCIISpace(bytes[last])) {
        last--;
    }
    result.hasIncompleteTrailer = (last >= 0 && bytes[last] != '}');

    /* A line can end with '}' yet still be an incomplete outer object. Treat the
       final line as buffering when it cannot be parsed as complete JSON. */
    if (last >= 0) {
        NSInteger s = last;
        while (s >= 0 && bytes[s] != '\n') {
            s--;
        }
        NSUInteger start = (NSUInteger)(s + 1);
        NSUInteger length = (NSUInteger)(last - s);
        BOOL complete = NO;
        if (length >= 2 && bytes[start] == '{' && bytes[last] == '}') {
            NSData *line = [data subdataWithRange:NSMakeRange(start, length)];
            complete = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL] != nil;
        }
        if (!complete) {
            /* If the window started inside this line, the parse failure may just
               mean the line is larger than our 64 KiB tail; do not stick Busy. */
            if (start > 0 || !tailTruncated) {
                result.hasIncompleteTrailer = YES;
            }
        }
    }

    NSUInteger end = n;
    while (end > 0) {
        NSInteger e = (NSInteger)end - 1;
        while (e >= 0 && MLCursorIsASCIISpace(bytes[e])) {
            e--;
        }
        if (e < 0) {
            break;
        }
        NSInteger s = e;
        while (s >= 0 && bytes[s] != '\n') {
            s--;
        }
        NSUInteger start = (NSUInteger)(s + 1);
        NSUInteger length = (NSUInteger)(e - s);
        if (length >= 2 && bytes[start] == '{' && bytes[e] == '}') {
            NSData *line = [data subdataWithRange:NSMakeRange(start, length)];
            id obj = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *dict = (NSDictionary *)obj;
                id type = dict[@"type"];
                if ([type isKindOfClass:[NSString class]]) {
                    if ([type isEqualToString:@"turn_ended"]) {
                        result.sawTurnEnded = YES;
                        id status = dict[@"status"];
                        result.endedStatus =
                            [status isKindOfClass:[NSString class]] ? status : nil;
                        id err = dict[@"error"];
                        if ([err isKindOfClass:[NSString class]]) {
                            result.endedError = (NSString *)err;
                        }
                        result.lastLineKind = @"turn_ended";
                        return result;
                    }
                    result.lastLineKind = type;
                    return result;
                }
                id role = dict[@"role"];
                if ([role isKindOfClass:[NSString class]]) {
                    result.lastLineKind = role;
                    return result;
                }
                result.lastLineKind = @"other";
                return result;
            }
        }
        end = (s >= 0) ? (NSUInteger)s : 0;
    }
    result.lastLineKind = @"unknown";
    return result;
}

#pragma mark - Cursor extension-host process scan

- (NSDictionary<NSString *, NSSet<NSString *> *> *)scanCursorHosts {
    NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *roles =
        [NSMutableDictionary dictionary];

    int bytes = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (bytes <= 0) {
        return @{};
    }
    int capacity = bytes / (int)sizeof(pid_t) + 32;
    pid_t *pids = calloc((size_t)capacity, sizeof(pid_t));
    if (!pids) {
        return @{};
    }
    int used = proc_listpids(PROC_ALL_PIDS, 0, pids, capacity * (int)sizeof(pid_t));
    int count = used > 0 ? used / (int)sizeof(pid_t) : 0;

    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) {
            continue;
        }
        char name[1024] = {0};
        if (proc_name(pid, name, (uint32_t)sizeof(name)) <= 0) {
            continue;
        }
        NSString *processName = [NSString stringWithUTF8String:name];
        if ([processName rangeOfString:@"cursor" options:NSCaseInsensitiveSearch].location ==
            NSNotFound) {
            continue;
        }
        NSArray<NSString *> *strings = [self processArgumentStrings:pid];
        if (strings.count == 0) {
            continue;
        }
        NSDictionary *env = [self cursorEnvFromStrings:strings];
        if (!env) {
            continue;
        }
        NSString *label = env[@"label"];
        NSString *role = env[@"role"] ?: @"unknown";
        if (label.length == 0) {
            continue;
        }
        NSString *key = label.lowercaseString;
        NSMutableSet *set = roles[key];
        if (!set) {
            set = [NSMutableSet set];
            roles[key] = set;
        }
        [set addObject:role.lowercaseString];
    }
    free(pids);

    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *key in roles) {
        out[key] = [roles[key] copy];
    }
    return out;
}

- (NSArray<NSString *> *)processArgumentStrings:(pid_t)pid {
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) {
        size = 256 * 1024;
    }
    if (size > 4 * 1024 * 1024) {
        size = 256 * 1024;
    }
    NSMutableData *data = [NSMutableData dataWithLength:size];
    size_t actual = size;
    if (sysctl(mib, 3, data.mutableBytes, &actual, NULL, 0) != 0 || actual <= 4) {
        return @[];
    }

    const uint8_t *bytes = data.bytes;
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    NSUInteger index = 4; /* argc */
    NSUInteger nuls = 0;
    BOOL sawLabel = NO;
    BOOL sawRole = NO;
    while (index < actual) {
        if (bytes[index] == 0) {
            nuls += 1;
            index += 1;
            if (nuls > 8 && strings.count > 4) {
                break;
            }
            continue;
        }
        nuls = 0;
        NSUInteger start = index;
        while (index < actual && bytes[index] != 0) {
            index++;
        }
        NSUInteger length = index - start;
        if (length > 0) {
            NSString *s = [[NSString alloc] initWithBytes:bytes + start
                                                    length:length
                                                  encoding:NSUTF8StringEncoding];
            if (s.length > 0 && ![self looksSecret:s]) {
                [strings addObject:s];
                if ([s hasPrefix:[MLCursorWorkspaceLabelKey stringByAppendingString:@"="]]) {
                    sawLabel = YES;
                }
                if ([s hasPrefix:[MLCursorExtensionHostRoleKey stringByAppendingString:@"="]]) {
                    sawRole = YES;
                }
            }
        }
        index += 1;
        if (strings.count > 120) {
            break;
        }
        if (sawLabel && sawRole) {
            break;
        }
    }
    return strings;
}

- (BOOL)looksSecret:(NSString *)s {
    NSString *lower = s.lowercaseString;
    if ([lower containsString:@"api-key"] || [lower containsString:@"apikey"]) {
        return YES;
    }
    if ([lower containsString:@"crsr_"]) {
        return YES;
    }
    if ([lower containsString:@"secret="] || [lower containsString:@"token="]) {
        return YES;
    }
    if ([lower hasPrefix:@"openai_"] || [lower hasPrefix:@"anthropic_"]) {
        return YES;
    }
    return NO;
}

- (nullable NSDictionary<NSString *, NSString *> *)cursorEnvFromStrings:
    (NSArray<NSString *> *)strings {
    BOOL isExtensionHost = NO;
    for (NSString *s in strings) {
        if ([s containsString:@"extension-host"] ||
            [s hasPrefix:[MLCursorExtensionHostRoleKey stringByAppendingString:@"="]] ||
            [s hasPrefix:@"VSCODE_PROCESS_TITLE=extension-host"]) {
            isExtensionHost = YES;
            break;
        }
    }
    if (!isExtensionHost) {
        return nil;
    }

    NSString *label = nil;
    NSString *role = nil;
    for (NSString *s in strings) {
        NSString *labelPrefix = [MLCursorWorkspaceLabelKey stringByAppendingString:@"="];
        NSString *rolePrefix = [MLCursorExtensionHostRoleKey stringByAppendingString:@"="];
        if ([s hasPrefix:labelPrefix]) {
            label = [s substringFromIndex:labelPrefix.length];
        } else if ([s hasPrefix:rolePrefix]) {
            role = [s substringFromIndex:rolePrefix.length];
        }
    }
    if (label.length == 0 || role.length == 0) {
        NSDictionary *fallback = [self parseProcessTitle:strings];
        if (label.length == 0) {
            label = fallback[@"label"];
        }
        if (role.length == 0) {
            role = fallback[@"role"];
        }
    }
    label = [label stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (label.length == 0) {
        return nil;
    }
    return @{@"label" : label, @"role" : role ?: @"unknown"};
}

- (nullable NSDictionary<NSString *, NSString *> *)parseProcessTitle:
    (NSArray<NSString *> *)strings {
    for (NSString *s in strings) {
        NSString *candidate = s;
        if ([s hasPrefix:@"VSCODE_PROCESS_TITLE="]) {
            candidate = [s substringFromIndex:@"VSCODE_PROCESS_TITLE=".length];
        }
        NSRange roleOpen = [candidate rangeOfString:@"extension-host ("];
        if (roleOpen.location == NSNotFound) {
            continue;
        }
        NSString *afterRole = [candidate substringFromIndex:NSMaxRange(roleOpen)];
        NSRange roleClose = [afterRole rangeOfString:@")"];
        if (roleClose.location == NSNotFound) {
            continue;
        }
        NSString *role = [afterRole substringToIndex:roleClose.location];
        NSString *rest = [[afterRole substringFromIndex:NSMaxRange(roleClose)]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRange bracket = [rest rangeOfString:@"["];
        if (bracket.location != NSNotFound) {
            rest = [rest substringToIndex:bracket.location];
        }
        rest = [rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (rest.length > 0) {
            return @{@"label" : rest, @"role" : role ?: @"unknown"};
        }
    }
    return nil;
}

#pragma mark - Housekeeping

- (void)pruneAt:(NSTimeInterval)now {
    if (now - self.lastPrune < 60.0) {
        return;
    }
    self.lastPrune = now;
    NSMutableArray<NSString *> *dead = [NSMutableArray array];
    for (NSString *path in self.samples) {
        MLCursorFileSample *sample = self.samples[path];
        if (now - sample.sampledAt > 2.0 * 60.0 * 60.0 ||
            ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [dead addObject:path];
        }
    }
    [self.samples removeObjectsForKeys:dead];
    if (self.agentStoreSizes.count > 2000) {
        [self.agentStoreSizes removeAllObjects];
    }
}

@end
