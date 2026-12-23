#import "MLChipLocatorController.h"

#import "MLChipLocatorPanel.h"
#import "MLConfigStore.h"
#import "MLCursorActivityMonitor.h"
#import "MLIconCache.h"
#import "MLRunningAppsMonitor.h"
#import "MLStrings.h"
#import "MLTaskbarController.h"
#import "MLTaskbarController+Categories.h"
#import "MLTaskbarHideStore.h"
#import "MLTaskbarView.h"
#import "MLWindowActivationMRU.h"
#import "MLZedActivityMonitor.h"

enum {
    MLChipLocatorDefaultVisibleRows = 10,
};

enum {
    MLChipLocatorPinnedLaunchSectionOrder = 9000,
    MLChipLocatorHiddenSectionOrder = 10000,
};

@interface MLChipLocatorCandidate : NSObject
@property (nonatomic, strong) MLTaskbarItem *item;
@property (nonatomic, strong) NSNumber *screenID;
@property (nonatomic, copy) NSString *screenName;
@property (nonatomic, assign) NSInteger sectionOrder; /* 0 = focus screen; pinned=9000; hidden=10000 */
@property (nonatomic, assign) BOOL isPinnedLaunch;   /* PinnedOnly —「快捷启动」 */
@property (nonatomic, assign) BOOL isHiddenChip;     /* HideChip path —「已隐藏」 */
@property (nonatomic, assign) NSInteger frozenIndex;  /* stable order while panel open */
@property (nonatomic, assign) CGFloat matchScore;
@property (nonatomic, copy) NSString *appName;
@end

@implementation MLChipLocatorCandidate
@end

@interface MLChipLocatorController () <MLChipLocatorPanelDelegate>
@property (nonatomic, strong) MLChipLocatorPanel *panel;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, strong) NSNumber *focusScreenID;
@property (nonatomic, copy) NSArray<MLChipLocatorCandidate *> *allCandidates;
@property (nonatomic, copy) NSArray<MLChipLocatorCandidate *> *filteredCandidates;
/**
 * filteredCandidates layout: [windows…][pinned launches…][hidden…]
 * 「显示全部」只裁 windows；快捷启动 / 已隐藏始终整段显示。
 */
@property (nonatomic, assign) NSUInteger filteredWindowCount;
@property (nonatomic, assign) NSUInteger filteredPinnedCount;
@property (nonatomic, assign) NSInteger highlightIndex;
@property (nonatomic, assign) BOOL showingAll;
@property (nonatomic, strong) id resignObserver;
@property (nonatomic, strong) id outsideClickMonitor;
@property (nonatomic, strong) NSTimer *busyAnimationTimer;
/** Ignore resign-key close while raiseOnly steals then returns focus. */
@property (nonatomic, assign) BOOL suppressResignClose;
@property (nonatomic, assign) NSInteger raiseShieldGeneration;
@property (nonatomic, assign) NSInteger previewDebounceGeneration;
/** After open, list order is frozen (no MRU reshuffle on preview). */
@property (nonatomic, assign) BOOL listOrderFrozen;
@end

@implementation MLChipLocatorController

#pragma mark - Fuzzy

/** Higher is better. 0 = no match. */
static CGFloat MLChipLocatorFuzzyScore(NSString *haystack, NSString *needle) {
    if (needle.length == 0) {
        return 1.0;
    }
    if (haystack.length == 0) {
        return 0.0;
    }
    NSString *h = haystack.localizedLowercaseString;
    NSString *n = needle.localizedLowercaseString;
    if ([h isEqualToString:n]) {
        return 1000.0;
    }
    if ([h hasPrefix:n]) {
        return 800.0 + (CGFloat)n.length;
    }
    NSRange sub = [h rangeOfString:n];
    if (sub.location != NSNotFound) {
        return 600.0 - (CGFloat)sub.location * 0.5 + (CGFloat)n.length;
    }
    /* Subsequence: a…b…c */
    NSUInteger hi = 0;
    NSUInteger gaps = 0;
    NSUInteger last = NSNotFound;
    for (NSUInteger ni = 0; ni < n.length; ni++) {
        unichar nc = [n characterAtIndex:ni];
        BOOL found = NO;
        while (hi < h.length) {
            unichar hc = [h characterAtIndex:hi];
            hi++;
            if (hc == nc) {
                found = YES;
                if (last != NSNotFound) {
                    gaps += (hi - 1) - last - 1;
                }
                last = hi - 1;
                break;
            }
        }
        if (!found) {
            return 0.0;
        }
    }
    return 300.0 - (CGFloat)gaps * 2.0 + (CGFloat)n.length;
}

static CGFloat MLChipLocatorBestScore(MLChipLocatorCandidate *c, NSString *query) {
    if (query.length == 0) {
        return 1.0;
    }
    CGFloat titleScore = MLChipLocatorFuzzyScore(c.item.title, query);
    CGFloat appScore = MLChipLocatorFuzzyScore(c.appName, query);
    CGFloat pathScore = 0;
    if (c.item.path.length > 0) {
        pathScore = MLChipLocatorFuzzyScore(c.item.path.lastPathComponent.stringByDeletingPathExtension,
                                            query) *
                    0.5;
    }
    CGFloat best = MAX(titleScore, MAX(appScore, pathScore));
    if (titleScore > 0 && titleScore >= appScore) {
        best += 5.0;
    }
    return best;
}

#pragma mark - Lifecycle

- (void)dealloc {
    [self uninstallObservers];
}

- (BOOL)isVisible {
    return self.visible;
}

- (void)toggle {
    if (self.visible) {
        [self hide];
    } else {
        [self show];
    }
}

- (void)show {
    if (!self.taskbar) {
        return;
    }
    if (self.visible) {
        [self reclaimPanelKeyFocus];
        return;
    }

    if ([self.delegate respondsToSelector:@selector(chipLocatorControllerWillShow:)]) {
        [self.delegate chipLocatorControllerWillShow:self];
    }

    NSScreen *screen = [MLConfigStore screenUnderMouse];
    self.focusScreenID = [[self class] screenIDForScreenPublic:screen];

    self.showingAll = NO;
    self.highlightIndex = 0;
    self.suppressResignClose = YES;
    self.listOrderFrozen = NO;

    if (!self.panel) {
        self.panel = [[MLChipLocatorPanel alloc] initPanel];
        self.panel.locatorDelegate = self;
    }
    self.panel.iconCache = self.taskbar.iconCache;
    self.panel.showingAll = NO;
    self.panel.query = @"";

    /* Build list once at open — order freezes after this. */
    [self rebuildCandidates];
    [self freezeCandidateOrder];
    [self applyFilterRaisingFirst:NO];

    [self.panel layoutForScreen:screen];
    self.panel.alphaValue = 0.01;
    self.visible = YES;

    [NSApp activateIgnoringOtherApps:YES];
    [self.panel makeKeyAndOrderFront:nil];
    [self.panel focusSearchField];

    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (reduce) {
        self.panel.alphaValue = 1.0;
    } else {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.14;
            self.panel.animator.alphaValue = 1.0;
        }];
    }

    [self installObservers];

    /* After the panel is key, soft-preview row 0 without stealing focus. */
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self.visible) {
            return;
        }
        self.suppressResignClose = NO;
        if (self.highlightIndex >= 0) {
            [self previewHighlighted];
        }
    });
}

- (void)hide {
    if (!self.visible) {
        return;
    }
    [self.busyAnimationTimer invalidate];
    self.busyAnimationTimer = nil;
    [self.panel persistFrameOrigin];
    [self uninstallObservers];
    self.visible = NO;
    self.listOrderFrozen = NO;
    self.suppressResignClose = NO;
    MLChipLocatorPanel *panel = self.panel;
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    void (^finish)(void) = ^{
        [panel orderOut:nil];
        panel.alphaValue = 1.0;
    };
    if (reduce || !panel) {
        finish();
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.12;
        panel.animator.alphaValue = 0.0;
    } completionHandler:finish];
}

- (void)reclaimPanelKeyFocus {
    if (!self.visible || !self.panel) {
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    [self.panel focusSearchField];
}

#pragma mark - Candidates

+ (NSNumber *)screenIDForScreenPublic:(NSScreen *)screen {
    if (!screen) {
        return @0;
    }
    id num = screen.deviceDescription[@"NSScreenNumber"];
    if ([num isKindOfClass:[NSNumber class]]) {
        return (NSNumber *)num;
    }
    return @(screen.hash);
}

- (NSString *)localizedNameForScreenID:(NSNumber *)sid {
    for (NSScreen *s in NSScreen.screens) {
        NSNumber *idNum = [[self class] screenIDForScreenPublic:s];
        if ([idNum isEqualToNumber:sid]) {
            if (s.localizedName.length > 0) {
                return s.localizedName;
            }
            break;
        }
    }
    return [NSString stringWithFormat:@"Display %@", sid ?: @0];
}

- (void)rebuildCandidates {
    NSDictionary<NSNumber *, NSArray<MLTaskbarItem *> *> *byScreen =
        [self.taskbar chipLocatorItemsByScreenID];
    MLWindowActivationMRU *mru = self.taskbar.activationMRU;

    NSMutableArray<NSNumber *> *screenOrder = [NSMutableArray array];
    if (self.focusScreenID) {
        [screenOrder addObject:self.focusScreenID];
    }
    NSMutableArray<NSNumber *> *others = [NSMutableArray array];
    for (NSNumber *sid in byScreen.allKeys) {
        if (self.focusScreenID && [sid isEqualToNumber:self.focusScreenID]) {
            continue;
        }
        [others addObject:sid];
    }
    [others sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSInteger ra = [mru rankForScreenID:a];
        NSInteger rb = [mru rankForScreenID:b];
        if (ra != rb) {
            return ra < rb ? NSOrderedAscending : NSOrderedDescending;
        }
        /* Main screen before others; then stable by screenID. */
        NSNumber *mainID = [[self class] screenIDForScreenPublic:NSScreen.mainScreen];
        BOOL aMain = mainID && [a isEqualToNumber:mainID];
        BOOL bMain = mainID && [b isEqualToNumber:mainID];
        if (aMain != bMain) {
            return aMain ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a compare:b];
    }];
    [screenOrder addObjectsFromArray:others];

    NSMutableArray<MLChipLocatorCandidate *> *all = [NSMutableArray array];
    NSMutableDictionary<NSString *, MLTaskbarItem *> *pinnedByPath = [NSMutableDictionary dictionary];
    NSInteger section = 0;
    for (NSNumber *sid in screenOrder) {
        NSArray<MLTaskbarItem *> *items = byScreen[sid];
        if (items.count == 0) {
            section++;
            continue;
        }
        NSString *name = [self localizedNameForScreenID:sid];
        NSMutableArray<MLChipLocatorCandidate *> *sectionCands = [NSMutableArray array];
        for (MLTaskbarItem *it in items) {
            /* Pinned-only (not running) →「快捷启动」分组，不混进窗口列表. */
            if (it.kind == MLTaskbarItemPinnedOnly) {
                if (it.path.length > 0) {
                    NSString *key = it.path.stringByStandardizingPath;
                    if (!pinnedByPath[key]) {
                        pinnedByPath[key] = it;
                    }
                }
                continue;
            }
            MLChipLocatorCandidate *c = [[MLChipLocatorCandidate alloc] init];
            c.item = it;
            c.screenID = sid;
            c.screenName = name;
            c.sectionOrder = section;
            c.appName = [self.taskbar displayNameForPath:it.path] ?: @"";
            [sectionCands addObject:c];
        }
        [sectionCands sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                              MLChipLocatorCandidate *b) {
            return [self compareCandidate:a to:b query:@""];
        }];
        [all addObjectsFromArray:sectionCands];
        section++;
    }

    /* Quick-launch: pinned apps with no open window — after windows, before hidden. */
    if (pinnedByPath.count > 0) {
        NSMutableArray<MLChipLocatorCandidate *> *pinnedCands = [NSMutableArray array];
        for (NSString *key in pinnedByPath) {
            MLTaskbarItem *it = pinnedByPath[key];
            MLChipLocatorCandidate *c = [[MLChipLocatorCandidate alloc] init];
            c.item = it;
            c.screenID = nil;
            c.screenName = @"";
            c.sectionOrder = MLChipLocatorPinnedLaunchSectionOrder;
            c.isPinnedLaunch = YES;
            c.appName = [self.taskbar displayNameForPath:it.path] ?: @"";
            [pinnedCands addObject:c];
        }
        [pinnedCands sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                             MLChipLocatorCandidate *b) {
            return [(a.appName ?: @"") localizedCompare:(b.appName ?: @"")];
        }];
        [all addObjectsFromArray:pinnedCands];
    }

    /* Hidden-from-taskbar but still running — always last section. */
    NSArray<MLTaskbarItem *> *hiddenItems = [self.taskbar chipLocatorHiddenRunningItems];
    if (hiddenItems.count > 0) {
        NSMutableArray<MLChipLocatorCandidate *> *hiddenCands = [NSMutableArray array];
        for (MLTaskbarItem *it in hiddenItems) {
            MLChipLocatorCandidate *c = [[MLChipLocatorCandidate alloc] init];
            c.item = it;
            c.screenID = nil;
            c.screenName = @"";
            c.sectionOrder = MLChipLocatorHiddenSectionOrder;
            c.isHiddenChip = YES;
            c.appName = [self.taskbar displayNameForPath:it.path] ?: @"";
            [hiddenCands addObject:c];
        }
        [hiddenCands sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                             MLChipLocatorCandidate *b) {
            return [self compareCandidate:a to:b query:@""];
        }];
        [all addObjectsFromArray:hiddenCands];
    }

    self.allCandidates = all;
}

- (void)freezeCandidateOrder {
    NSInteger i = 0;
    for (MLChipLocatorCandidate *c in self.allCandidates) {
        c.frozenIndex = i++;
    }
    self.listOrderFrozen = YES;
}

- (NSComparisonResult)compareCandidate:(MLChipLocatorCandidate *)a
                                    to:(MLChipLocatorCandidate *)b
                                 query:(NSString *)query {
    if (query.length > 0) {
        if (a.matchScore != b.matchScore) {
            return a.matchScore > b.matchScore ? NSOrderedAscending : NSOrderedDescending;
        }
        /* Keep open-time relative order among equal scores. */
        if (self.listOrderFrozen && a.frozenIndex != b.frozenIndex) {
            return a.frozenIndex < b.frozenIndex ? NSOrderedAscending : NSOrderedDescending;
        }
    }
    if (self.listOrderFrozen) {
        if (a.frozenIndex != b.frozenIndex) {
            return a.frozenIndex < b.frozenIndex ? NSOrderedAscending : NSOrderedDescending;
        }
        return NSOrderedSame;
    }
    MLWindowActivationMRU *mru = self.taskbar.activationMRU;
    NSInteger ra;
    NSInteger rb;
    if (a.item.windowID != 0) {
        ra = [mru rankForWindowID:a.item.windowID];
    } else {
        ra = [mru rankForPath:a.item.path];
    }
    if (b.item.windowID != 0) {
        rb = [mru rankForWindowID:b.item.windowID];
    } else {
        rb = [mru rankForPath:b.item.path];
    }
    if (ra != rb) {
        return ra < rb ? NSOrderedAscending : NSOrderedDescending;
    }
    if (a.item.seenOrder != b.item.seenOrder) {
        if (a.item.seenOrder == 0) {
            return NSOrderedDescending;
        }
        if (b.item.seenOrder == 0) {
            return NSOrderedAscending;
        }
        return a.item.seenOrder < b.item.seenOrder ? NSOrderedAscending : NSOrderedDescending;
    }
    return [(a.item.title ?: @"") compare:(b.item.title ?: @"")];
}

/** While open: refresh titles / drop closed windows without reshuffling order. */
- (void)refreshFrozenCandidatesInPlace {
    NSDictionary<NSNumber *, NSArray<MLTaskbarItem *> *> *byScreen =
        [self.taskbar chipLocatorItemsByScreenID];
    NSMutableDictionary<NSString *, MLTaskbarItem *> *live = [NSMutableDictionary dictionary];
    for (NSNumber *sid in byScreen) {
        for (MLTaskbarItem *it in byScreen[sid]) {
            NSString *key = nil;
            if (it.windowID != 0) {
                key = [NSString stringWithFormat:@"w:%u", (unsigned)it.windowID];
            } else if (it.path.length > 0) {
                key = [NSString stringWithFormat:@"p:%ld:%@", (long)it.kind, it.path];
            }
            if (key) {
                live[key] = it;
            }
        }
    }
    for (MLTaskbarItem *it in [self.taskbar chipLocatorHiddenRunningItems]) {
        NSString *key = nil;
        if (it.windowID != 0) {
            key = [NSString stringWithFormat:@"w:%u", (unsigned)it.windowID];
        } else if (it.path.length > 0) {
            key = [NSString stringWithFormat:@"h:%ld:%@", (long)it.kind, it.path];
        }
        if (key) {
            live[key] = it;
        }
    }
    NSMutableArray<MLChipLocatorCandidate *> *kept = [NSMutableArray array];
    for (MLChipLocatorCandidate *c in self.allCandidates) {
        NSString *key = nil;
        if (c.isHiddenChip) {
            if (c.item.windowID != 0) {
                key = [NSString stringWithFormat:@"w:%u", (unsigned)c.item.windowID];
            } else if (c.item.path.length > 0) {
                key = [NSString stringWithFormat:@"h:%ld:%@", (long)c.item.kind, c.item.path];
            }
        } else if (c.isPinnedLaunch) {
            if (c.item.path.length > 0) {
                key = [NSString stringWithFormat:@"p:%ld:%@", (long)MLTaskbarItemPinnedOnly,
                                                   c.item.path];
            }
        } else if (c.item.windowID != 0) {
            key = [NSString stringWithFormat:@"w:%u", (unsigned)c.item.windowID];
        } else if (c.item.path.length > 0) {
            key = [NSString stringWithFormat:@"p:%ld:%@", (long)c.item.kind, c.item.path];
        }
        MLTaskbarItem *fresh = key ? live[key] : nil;
        if (!fresh) {
            continue; /* window closed / unhidden / unpinned — drop */
        }
        /* Pinned-only may have become a running window — drop from launch section. */
        if (c.isPinnedLaunch && fresh.kind != MLTaskbarItemPinnedOnly) {
            continue;
        }
        c.item = fresh;
        c.appName = [self.taskbar displayNameForPath:fresh.path] ?: c.appName;
        [kept addObject:c];
    }
    self.allCandidates = kept;
}

- (void)applyFilterRaisingFirst:(BOOL)raiseFirst {
    NSString *query = self.panel.query ?: @"";
    NSMutableArray<MLChipLocatorCandidate *> *windows = [NSMutableArray array];
    NSMutableArray<MLChipLocatorCandidate *> *pinned = [NSMutableArray array];
    NSMutableArray<MLChipLocatorCandidate *> *hidden = [NSMutableArray array];

    /* Window chips keep per-display section grouping; pinned / hidden are separate. */
    NSInteger maxSection = -1;
    for (MLChipLocatorCandidate *c in self.allCandidates) {
        if (c.isHiddenChip || c.isPinnedLaunch) {
            continue;
        }
        if (c.sectionOrder > maxSection) {
            maxSection = c.sectionOrder;
        }
    }
    for (NSInteger sec = 0; sec <= maxSection; sec++) {
        NSMutableArray<MLChipLocatorCandidate *> *bucket = [NSMutableArray array];
        for (MLChipLocatorCandidate *c in self.allCandidates) {
            if (c.isHiddenChip || c.isPinnedLaunch || c.sectionOrder != sec) {
                continue;
            }
            CGFloat score = MLChipLocatorBestScore(c, query);
            if (query.length > 0 && score <= 0) {
                continue;
            }
            c.matchScore = score;
            [bucket addObject:c];
        }
        [bucket sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                        MLChipLocatorCandidate *b) {
            return [self compareCandidate:a to:b query:query];
        }];
        [windows addObjectsFromArray:bucket];
    }

    for (MLChipLocatorCandidate *c in self.allCandidates) {
        if (!c.isPinnedLaunch) {
            continue;
        }
        CGFloat score = MLChipLocatorBestScore(c, query);
        if (query.length > 0 && score <= 0) {
            continue;
        }
        c.matchScore = score;
        [pinned addObject:c];
    }
    [pinned sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                    MLChipLocatorCandidate *b) {
        if (query.length > 0 && a.matchScore != b.matchScore) {
            return a.matchScore > b.matchScore ? NSOrderedAscending : NSOrderedDescending;
        }
        return [(a.appName ?: @"") localizedCompare:(b.appName ?: @"")];
    }];

    for (MLChipLocatorCandidate *c in self.allCandidates) {
        if (!c.isHiddenChip) {
            continue;
        }
        CGFloat score = MLChipLocatorBestScore(c, query);
        if (query.length > 0 && score <= 0) {
            continue;
        }
        c.matchScore = score;
        [hidden addObject:c];
    }
    [hidden sortUsingComparator:^NSComparisonResult(MLChipLocatorCandidate *a,
                                                    MLChipLocatorCandidate *b) {
        return [self compareCandidate:a to:b query:query];
    }];

    NSMutableArray<MLChipLocatorCandidate *> *filtered = [NSMutableArray array];
    [filtered addObjectsFromArray:windows];
    [filtered addObjectsFromArray:pinned];
    [filtered addObjectsFromArray:hidden];
    self.filteredWindowCount = windows.count;
    self.filteredPinnedCount = pinned.count;
    self.filteredCandidates = filtered;
    if (self.highlightIndex >= (NSInteger)filtered.count) {
        self.highlightIndex = filtered.count > 0 ? 0 : -1;
    }
    if (self.highlightIndex < 0 && filtered.count > 0) {
        self.highlightIndex = 0;
    }
    [self rebuildPanelRows];
    if (raiseFirst && self.highlightIndex >= 0) {
        [self schedulePreviewHighlighted];
    }
}

- (NSString *)subtitleForCandidate:(MLChipLocatorCandidate *)c {
    MLTaskbarItem *it = c.item;
    if (c.isHiddenChip) {
        NSString *hiddenTag = [MLStrings t:@"locator.subtitle_hidden"];
        if (it.kind == MLTaskbarItemRunningWindow && c.appName.length > 0) {
            return [NSString stringWithFormat:@"%@ · %@", c.appName, hiddenTag];
        }
        return hiddenTag;
    }
    if (c.isPinnedLaunch || it.kind == MLTaskbarItemPinnedOnly) {
        return [MLStrings t:@"locator.subtitle_launch"];
    }
    if (it.kind == MLTaskbarItemRunningWindow) {
        return c.appName.length > 0 ? c.appName : @"";
    }
    if (it.kind == MLTaskbarItemRunningNoWindow) {
        return [MLStrings t:@"locator.subtitle_running"];
    }
    return c.appName ?: @"";
}

/** Candidate indices currently shown in the panel (for ↑↓). */
- (NSArray<NSNumber *> *)visibleCandidateIndices {
    NSUInteger windowCount = self.filteredWindowCount;
    NSUInteger pinnedCount = self.filteredPinnedCount;
    NSUInteger total = self.filteredCandidates.count;
    NSUInteger afterWindows = windowCount + pinnedCount;
    if (afterWindows > total) {
        afterWindows = total;
        if (windowCount > afterWindows) {
            windowCount = afterWindows;
        }
        pinnedCount = afterWindows - windowCount;
    }
    NSUInteger hiddenCount = total - afterWindows;
    NSUInteger visibleWindows =
        self.showingAll ? windowCount
                        : MIN(windowCount, (NSUInteger)MLChipLocatorDefaultVisibleRows);
    NSMutableArray<NSNumber *> *idxs = [NSMutableArray array];
    for (NSUInteger i = 0; i < visibleWindows; i++) {
        [idxs addObject:@(i)];
    }
    for (NSUInteger i = 0; i < pinnedCount; i++) {
        [idxs addObject:@(windowCount + i)];
    }
    for (NSUInteger i = 0; i < hiddenCount; i++) {
        [idxs addObject:@(afterWindows + i)];
    }
    return idxs;
}

- (void)syncBusyAnimationTimer {
    BOOL anyBusy = NO;
    for (MLChipLocatorCandidate *c in self.filteredCandidates) {
        if (c.item.busy) {
            anyBusy = YES;
            break;
        }
    }
    if (anyBusy && self.visible) {
        if (self.busyAnimationTimer) {
            return;
        }
        __weak typeof(self) weakSelf = self;
        self.busyAnimationTimer =
            [NSTimer timerWithTimeInterval:0.07
                                   repeats:YES
                                     block:^(NSTimer *timer) {
                                         (void)timer;
                                         __strong typeof(weakSelf) self = weakSelf;
                                         if (!self || !self.visible) {
                                             return;
                                         }
                                         [self.panel tickBusyAnimation];
                                     }];
        [[NSRunLoop mainRunLoop] addTimer:self.busyAnimationTimer
                                  forMode:NSRunLoopCommonModes];
    } else {
        [self.busyAnimationTimer invalidate];
        self.busyAnimationTimer = nil;
    }
}

- (void)appendCandidateRow:(MLChipLocatorCandidate *)c
                   atIndex:(NSUInteger)idx
                   toRows:(NSMutableArray<MLChipLocatorRow *> *)rows {
    MLChipLocatorRow *row = [[MLChipLocatorRow alloc] init];
    row.candidateIndex = (NSInteger)idx;
    row.title = c.item.title.length > 0 ? c.item.title : c.appName;
    row.subtitle = [self subtitleForCandidate:c];
    row.iconPath = c.item.path;
    row.busy = c.item.busy;
    [self applyCloseActionToRow:row fromCandidate:c];
    [rows addObject:row];
}

- (void)rebuildPanelRows {
    NSArray<MLChipLocatorCandidate *> *filtered = self.filteredCandidates ?: @[];
    NSMutableArray<MLChipLocatorRow *> *rows = [NSMutableArray array];
    NSUInteger windowCount = self.filteredWindowCount;
    NSUInteger pinnedCount = self.filteredPinnedCount;
    if (windowCount > filtered.count) {
        windowCount = filtered.count;
    }
    if (windowCount + pinnedCount > filtered.count) {
        pinnedCount = filtered.count - windowCount;
    }
    NSUInteger afterWindows = windowCount + pinnedCount;
    NSUInteger hiddenCount = filtered.count - afterWindows;

    if (filtered.count == 0) {
        MLChipLocatorRow *empty = [[MLChipLocatorRow alloc] init];
        empty.isEmptyPlaceholder = YES;
        empty.candidateIndex = -1;
        NSString *q = self.panel.query ?: @"";
        empty.title = q.length > 0 ? [MLStrings t:@"locator.no_match"]
                                   : [MLStrings t:@"locator.empty"];
        [rows addObject:empty];
        self.panel.highlightedCandidateIndex = -1;
        self.panel.rows = rows;
        [self.panel updateEmptyMessage:nil];
        [self.panel reloadListKeepingHighlight:NO];
        return;
    }

    /* 「显示全部」只裁窗口列表；快捷启动 / 已隐藏始终整段显示. */
    NSUInteger visibleWindows =
        self.showingAll ? windowCount
                        : MIN(windowCount, (NSUInteger)MLChipLocatorDefaultVisibleRows);
    NSInteger lastSection = -1;
    BOOL multiScreen = NO;
    for (NSUInteger i = 0; i < windowCount; i++) {
        MLChipLocatorCandidate *c = filtered[i];
        if (c.screenID) {
            for (NSUInteger j = i + 1; j < windowCount; j++) {
                MLChipLocatorCandidate *o = filtered[j];
                if (o.screenID && ![o.screenID isEqualToNumber:c.screenID]) {
                    multiScreen = YES;
                    break;
                }
            }
            break;
        }
    }
    if (NSScreen.screens.count > 1) {
        multiScreen = YES;
    }

    for (NSUInteger i = 0; i < visibleWindows; i++) {
        MLChipLocatorCandidate *c = filtered[i];
        if (multiScreen && c.sectionOrder != lastSection) {
            MLChipLocatorRow *hdr = [[MLChipLocatorRow alloc] init];
            hdr.isSectionHeader = YES;
            hdr.candidateIndex = -1;
            BOOL isFocus = self.focusScreenID && [c.screenID isEqualToNumber:self.focusScreenID];
            NSString *fmt = isFocus ? [MLStrings t:@"locator.section_this_display"]
                                    : [MLStrings t:@"locator.section_display"];
            hdr.headerTitle = [NSString stringWithFormat:fmt, c.screenName ?: @""];
            [rows addObject:hdr];
            lastSection = c.sectionOrder;
        }
        [self appendCandidateRow:c atIndex:i toRows:rows];
    }

    if (!self.showingAll && windowCount > (NSUInteger)MLChipLocatorDefaultVisibleRows) {
        MLChipLocatorRow *footer = [[MLChipLocatorRow alloc] init];
        footer.isShowAllFooter = YES;
        footer.candidateIndex = -1;
        footer.remainingHiddenCount =
            windowCount - (NSUInteger)MLChipLocatorDefaultVisibleRows;
        [rows addObject:footer];
    } else if (self.showingAll && windowCount > (NSUInteger)MLChipLocatorDefaultVisibleRows) {
        MLChipLocatorRow *footer = [[MLChipLocatorRow alloc] init];
        footer.isShowAllFooter = YES;
        footer.candidateIndex = -1;
        [rows addObject:footer];
    }

    if (pinnedCount > 0) {
        MLChipLocatorRow *hdr = [[MLChipLocatorRow alloc] init];
        hdr.isSectionHeader = YES;
        hdr.candidateIndex = -1;
        hdr.headerTitle = [MLStrings t:@"locator.section_pinned_launch"];
        [rows addObject:hdr];
        for (NSUInteger i = 0; i < pinnedCount; i++) {
            NSUInteger idx = windowCount + i;
            [self appendCandidateRow:filtered[idx] atIndex:idx toRows:rows];
        }
    }

    if (hiddenCount > 0) {
        MLChipLocatorRow *hdr = [[MLChipLocatorRow alloc] init];
        hdr.isSectionHeader = YES;
        hdr.candidateIndex = -1;
        hdr.headerTitle = [MLStrings t:@"locator.section_hidden"];
        [rows addObject:hdr];
        for (NSUInteger i = 0; i < hiddenCount; i++) {
            NSUInteger idx = afterWindows + i;
            [self appendCandidateRow:filtered[idx] atIndex:idx toRows:rows];
        }
    }

    NSArray<NSNumber *> *vis = [self visibleCandidateIndices];
    BOOL highlightVisible = NO;
    for (NSNumber *n in vis) {
        if (n.integerValue == self.highlightIndex) {
            highlightVisible = YES;
            break;
        }
    }
    if (!highlightVisible) {
        self.highlightIndex = vis.count > 0 ? vis.firstObject.integerValue : -1;
    }
    self.panel.highlightedCandidateIndex = self.highlightIndex;
    self.panel.showingAll = self.showingAll;
    self.panel.rows = rows;
    [self.panel updateEmptyMessage:nil];
    [self.panel reloadListKeepingHighlight:YES];
    [self syncBusyAnimationTimer];
}

#pragma mark - Raise

/** Live preview — no app activate, panel keeps typing focus. */
- (void)previewHighlighted {
    if (self.highlightIndex < 0 ||
        self.highlightIndex >= (NSInteger)self.filteredCandidates.count) {
        return;
    }
    MLChipLocatorCandidate *c = self.filteredCandidates[(NSUInteger)self.highlightIndex];
    [self.taskbar previewRaiseItem:c.item];
}

- (void)schedulePreviewHighlighted {
    self.previewDebounceGeneration += 1;
    NSInteger gen = self.previewDebounceGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || !self.visible || gen != self.previewDebounceGeneration) {
                           return;
                       }
                       [self previewHighlighted];
                   });
}

- (void)confirmHighlighted {
    if (self.highlightIndex < 0 ||
        self.highlightIndex >= (NSInteger)self.filteredCandidates.count) {
        [self hide];
        return;
    }
    MLChipLocatorCandidate *c = self.filteredCandidates[(NSUInteger)self.highlightIndex];
    /* Final confirm may activate the app; close panel first so resign doesn't fight us. */
    self.suppressResignClose = YES;
    BOOL wasHidden = c.isHiddenChip;
    NSString *unhidePath = wasHidden ? [c.item.path copy] : nil;
    MLTaskbarItem *item = c.item;
    [self hide];
    if (unhidePath.length > 0) {
        /* Selecting a hidden chip restores it to the taskbar (same as「显示隐藏芯片」). */
        [self.taskbar unhideTaskChipPath:unhidePath];
    }
    [self.taskbar raiseOnlyItem:item];
}

#pragma mark - Panel delegate

- (void)chipLocatorPanelQueryDidChange:(MLChipLocatorPanel *)panel {
    (void)panel;
    self.highlightIndex = 0;
    [self applyFilterRaisingFirst:YES];
}

- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didMoveHighlightBy:(NSInteger)delta {
    (void)panel;
    NSArray<NSNumber *> *vis = [self visibleCandidateIndices];
    if (vis.count == 0) {
        return;
    }
    NSInteger pos = NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)vis.count; i++) {
        if (vis[(NSUInteger)i].integerValue == self.highlightIndex) {
            pos = i;
            break;
        }
    }
    if (pos == NSNotFound) {
        pos = 0;
    } else {
        pos += delta;
        if (pos < 0) {
            pos = (NSInteger)vis.count - 1;
        } else if (pos >= (NSInteger)vis.count) {
            pos = 0;
        }
    }
    NSInteger next = vis[(NSUInteger)pos].integerValue;
    self.highlightIndex = next;
    self.panel.highlightedCandidateIndex = next;
    [self.panel reloadListKeepingHighlight:YES];
    [self previewHighlighted];
}

- (void)chipLocatorPanelDidConfirm:(MLChipLocatorPanel *)panel {
    (void)panel;
    [self confirmHighlighted];
}

- (void)chipLocatorPanelDidCancel:(MLChipLocatorPanel *)panel {
    NSString *q = panel.query ?: @"";
    if (q.length > 0) {
        panel.query = @"";
        self.highlightIndex = 0;
        [self applyFilterRaisingFirst:YES];
        return;
    }
    [self hide];
}

- (void)chipLocatorPanelDidClickShowAll:(MLChipLocatorPanel *)panel {
    (void)panel;
    self.showingAll = !self.showingAll;
    self.panel.showingAll = self.showingAll;
    [self rebuildPanelRows];
}

- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didClickRow:(NSInteger)row {
    (void)panel;
    if (row < 0 || row >= (NSInteger)self.filteredCandidates.count) {
        return;
    }
    self.highlightIndex = row;
    [self confirmHighlighted];
}

- (void)applyCloseActionToRow:(MLChipLocatorRow *)row
                fromCandidate:(MLChipLocatorCandidate *)c {
    MLTaskbarItem *it = c.item;
    if (it.kind == MLTaskbarItemRunningWindow && it.windowID != 0) {
        row.canClose = YES;
        row.closeToolTip = [MLStrings t:@"locator.close_item"];
    } else if (it.kind == MLTaskbarItemRunningNoWindow && it.pid > 0) {
        row.canClose = YES;
        row.closeToolTip = [MLStrings t:@"locator.quit_item"];
    } else {
        row.canClose = NO;
        row.closeToolTip = nil;
    }
}

- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didClickCloseCandidateIndex:(NSInteger)index {
    (void)panel;
    if (index < 0 || index >= (NSInteger)self.filteredCandidates.count) {
        return;
    }
    MLChipLocatorCandidate *c = self.filteredCandidates[(NSUInteger)index];
    /* Keep panel open; runningAppsDidChange will drop the closed row. */
    self.suppressResignClose = YES;
    [self.taskbar closeWindowForItem:c.item];
    NSInteger gen = ++self.raiseShieldGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || gen != self.raiseShieldGeneration) {
                           return;
                       }
                       self.suppressResignClose = NO;
                       if (self.visible) {
                           [self.panel focusSearchField];
                       }
                   });
}

- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didHoverCandidateIndex:(NSInteger)index {
    (void)panel;
    if (index < 0 || index >= (NSInteger)self.filteredCandidates.count) {
        return;
    }
    if (self.highlightIndex == index) {
        return;
    }
    self.highlightIndex = index;
    self.panel.highlightedCandidateIndex = index;
    [self schedulePreviewHighlighted];
}

#pragma mark - Observers

- (void)installObservers {
    [self uninstallObservers];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(runningAppsDidChange:)
                                                 name:MLRunningAppsDidChangeNotification
                                               object:self.taskbar.monitor];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(runningAppsDidChange:)
                                                 name:MLTaskbarHideDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(aiActivityDidChange:)
                                                 name:MLCursorActivityDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(aiActivityDidChange:)
                                                 name:MLZedActivityDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(aiActivityDidChange:)
                                                 name:MLCursorTurnEndedNotification
                                               object:nil];
    __weak typeof(self) weakSelf = self;
    self.resignObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResignKeyNotification
                                                          object:self.panel
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          __strong typeof(weakSelf) self = weakSelf;
                                                          if (!self || !self.visible || self.suppressResignClose) {
                                                              return;
                                                          }
                                                          /* Lost key focus (click other app / desktop) → close. */
                                                          [self hide];
                                                      }];
    /* Clicks outside our windows while we stay key (rare) or after raise races. */
    self.outsideClickMonitor =
        [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                               handler:^(NSEvent *event) {
                                                   __strong typeof(weakSelf) self = weakSelf;
                                                   if (!self || !self.visible || self.suppressResignClose) {
                                                       return;
                                                   }
                                                   NSPoint screenPt = [NSEvent mouseLocation];
                                                   if (!NSPointInRect(screenPt, self.panel.frame)) {
                                                       dispatch_async(dispatch_get_main_queue(), ^{
                                                           if (self.visible && !self.suppressResignClose) {
                                                               [self hide];
                                                           }
                                                       });
                                                   }
                                                   (void)event;
                                               }];
}

- (void)uninstallObservers {
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLRunningAppsDidChangeNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLTaskbarHideDidChangeNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLCursorActivityDidChangeNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLZedActivityDidChangeNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLCursorTurnEndedNotification
                                                  object:nil];
    if (self.resignObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:self.resignObserver];
        self.resignObserver = nil;
    }
    if (self.outsideClickMonitor) {
        [NSEvent removeMonitor:self.outsideClickMonitor];
        self.outsideClickMonitor = nil;
    }
    [self.busyAnimationTimer invalidate];
    self.busyAnimationTimer = nil;
}

- (void)aiActivityDidChange:(NSNotification *)note {
    (void)note;
    if (!self.visible) {
        return;
    }
    /* Busy flags live on bar items — refresh copies then redraw rows. */
    if (self.listOrderFrozen) {
        [self refreshFrozenCandidatesInPlace];
    }
    [self rebuildPanelRows];
}

- (void)runningAppsDidChange:(NSNotification *)note {
    (void)note;
    if (!self.visible) {
        return;
    }
    NSInteger prevHighlight = self.highlightIndex;
    CGWindowID prevWID = 0;
    NSString *prevPath = nil;
    if (prevHighlight >= 0 && prevHighlight < (NSInteger)self.filteredCandidates.count) {
        MLTaskbarItem *it = self.filteredCandidates[(NSUInteger)prevHighlight].item;
        prevWID = it.windowID;
        prevPath = it.path;
    }
    /* Never reshuffle by MRU while open — only refresh / prune in place. */
    if (self.listOrderFrozen) {
        [self refreshFrozenCandidatesInPlace];
    } else {
        [self rebuildCandidates];
        [self freezeCandidateOrder];
    }
    [self applyFilterRaisingFirst:NO];

    /* Try to keep highlight on same identity (same list slot preference). */
    NSInteger found = -1;
    for (NSInteger i = 0; i < (NSInteger)self.filteredCandidates.count; i++) {
        MLTaskbarItem *it = self.filteredCandidates[(NSUInteger)i].item;
        if (prevWID != 0 && it.windowID == prevWID) {
            found = i;
            break;
        }
        if (prevWID == 0 && prevPath.length > 0 && it.windowID == 0 &&
            [it.path isEqualToString:prevPath]) {
            found = i;
            break;
        }
    }
    if (found >= 0) {
        self.highlightIndex = found;
    } else if (prevHighlight >= 0 && prevHighlight < (NSInteger)self.filteredCandidates.count) {
        self.highlightIndex = prevHighlight;
    } else if (self.filteredCandidates.count > 0) {
        self.highlightIndex = MIN(prevHighlight, (NSInteger)self.filteredCandidates.count - 1);
        if (self.highlightIndex < 0) {
            self.highlightIndex = 0;
        }
    } else {
        self.highlightIndex = -1;
    }
    self.panel.highlightedCandidateIndex = self.highlightIndex;
    [self rebuildPanelRows];
}

@end
