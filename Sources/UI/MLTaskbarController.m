#import "MLTaskbarController+Private.h"

#import "MLAudioActivityMonitor.h"
#import "MLAppAudioMuteController.h"
#import "MLIconCache.h"
#import "MLMinimizeInterceptor.h"
#import "MLRunningAppsMonitor.h"
#import "MLTaskbarPinStore.h"
#import "MLTaskbarHideStore.h"
#import "MLTaskbarCornerIconStore.h"
#import "MLTaskbarCornerIconEditor.h"
#import "MLTaskbarView.h"
#import "MLWindowActivationMRU.h"
#import "MLWorkAreaEnforcer.h"

#import <ApplicationServices/ApplicationServices.h>

@implementation MLTaskbarController

- (instancetype)initWithPinStore:(MLTaskbarPinStore *)pins
                       hideStore:(MLTaskbarHideStore *)hide
                  cornerIconStore:(MLTaskbarCornerIconStore *)cornerIcons
                         monitor:(MLRunningAppsMonitor *)monitor
                       iconCache:(MLIconCache *)icons {
    self = [super init];
    if (self) {
        _pinStore = pins;
        _hideStore = hide;
        _cornerIconStore = cornerIcons;
        _monitor = monitor;
        _iconCache = icons;
        _activationMRU = [[MLWindowActivationMRU alloc] init];
        _enabled = YES;
        _bars = [NSMutableArray array];
        _displayNameCache = [NSMutableDictionary dictionary];
        _runtimeTitlesByPath = [NSMutableDictionary dictionary];
        _runtimeTitlesByPid = [NSMutableDictionary dictionary];
        _fullscreenHideStreaks = [NSMutableDictionary dictionary];
        _lastStableWindowCountByScreen = [NSMutableDictionary dictionary];
        _frozenItemsByScreenID = [NSMutableDictionary dictionary];
        _chipScreenAffinityByWid = [NSMutableDictionary dictionary];
        _fullscreenScreenIDs = [NSSet set];
        _desktopRevealScreenIDs = [NSSet set];
        _itemsFrozenForDesktopReveal = NO;
        _lastStableLiveWindowCount = 0;
        _freezeLiveBaseline = 0;
        _desktopRevealArmTime = 0;
        _desktopPeekUserArmed = NO;
        _stickyDisplayUntil = 0;
        _audioIndicatorEnabled = YES;
        _aiActivityIndicatorEnabled = YES;
        _zedActivity = [[MLZedActivityMonitor alloc] init];
        _cursorActivity = [[MLCursorActivityMonitor alloc] init];
        _searchButtonEnabled = YES;
        _showDesktopSessionActive = NO;
        _showDesktopSessionItems = [NSMutableArray array];
        if (_cornerIconStore) {
            _cornerIconEditor = [[MLTaskbarCornerIconEditor alloc] initWithStore:_cornerIconStore];
        }
    }
    return self;
}
- (void)dealloc {
    [self stop];
}
+ (NSNumber *)screenIDForScreen:(NSScreen *)screen {
    if (!screen) {
        return @0;
    }
    id num = screen.deviceDescription[@"NSScreenNumber"];
    if ([num isKindOfClass:[NSNumber class]]) {
        return (NSNumber *)num;
    }
    return @(screen.hash);
}
- (void)start {
    if (self.started) {
        return;
    }
    if (!self.enabled) {
        return;
    }
    self.started = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(softStateDidChange:)
                                                 name:MLWindowSoftStateDidChangeNotification
                                               object:self.monitor.softState];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(pinsDidChange:)
                                                 name:MLTaskbarPinsDidChangeNotification
                                               object:self.pinStore];
    if (self.hideStore) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(hideDidChange:)
                                                     name:MLTaskbarHideDidChangeNotification
                                                   object:self.hideStore];
    }
    if (self.cornerIconStore) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(cornerIconsDidChange:)
                                                     name:MLTaskbarCornerIconsDidChangeNotification
                                                   object:self.cornerIconStore];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(runningDidChange:)
                                                 name:MLRunningAppsDidChangeNotification
                                               object:self.monitor];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(frontWindowDidChange:)
                                                 name:MLRunningAppsFrontWindowDidChangeNotification
                                               object:self.monitor];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(screenParamsChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification
                                               object:nil];
    NSNotificationCenter *wsnc = [[NSWorkspace sharedWorkspace] notificationCenter];
    [wsnc addObserver:self
             selector:@selector(frontAppDidChange:)
                 name:NSWorkspaceDidActivateApplicationNotification
               object:nil];
    [wsnc addObserver:self
             selector:@selector(activeSpaceDidChange:)
                 name:NSWorkspaceActiveSpaceDidChangeNotification
               object:nil];
    if (self.audioActivity && self.audioIndicatorEnabled) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(audioActivityDidChange:)
                                                     name:MLAudioActivityDidChangeNotification
                                                   object:self.audioActivity];
        [self.audioActivity start];
    }
    if (self.zedActivity && self.aiActivityIndicatorEnabled) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLZedActivityDidChangeNotification
                                                   object:self.zedActivity];
        [self.zedActivity start];
    }
    if (self.cursorActivity && self.aiActivityIndicatorEnabled) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLCursorActivityDidChangeNotification
                                                   object:self.cursorActivity];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLCursorTurnEndedNotification
                                                   object:self.cursorActivity];
        [self.cursorActivity start];
    }

    [self.monitor start];
    /* Allow Show Desktop freeze only after census has settled (avoid startup false peek). */
    self.desktopRevealArmTime = [NSDate date].timeIntervalSinceReferenceDate + 1.0;
    self.lastStableLiveWindowCount = 0;
    self.freezeLiveBaseline = 0;
    self.itemsFrozenForDesktopReveal = NO;
    self.desktopRevealScreenIDs = [NSSet set];
    self.desktopPeekUserArmed = NO;
    [self.frozenItemsByScreenID removeAllObjects];
    [self.chipScreenAffinityByWid removeAllObjects];

    [self syncBarsToScreens];
    [self scheduleStartupVisibilityRechecks];
    [self updateVisibilitySafetyTimer];

    self.minimizeInterceptor = [[MLMinimizeInterceptor alloc] init];
    self.minimizeInterceptor.taskbar = self;
    [self.minimizeInterceptor start];

    self.workAreaEnforcer = [[MLWorkAreaEnforcer alloc] init];
    self.workAreaEnforcer.monitor = self.monitor;
    self.workAreaEnforcer.barHeight = (CGFloat)MLTaskbarBarHeight;
    [self.workAreaEnforcer start];
}
- (void)stop {
    if (!self.started) {
        return;
    }
    self.started = NO;
    self.fullscreenCheckPending = NO;
    self.startupVisibilityGeneration += 1;
    [self cancelItemsCommitTimer];
    [self.visibilitySafetyTimer invalidate];
    self.visibilitySafetyTimer = nil;
    self.fullscreenScreenIDs = [NSSet set];
    self.desktopRevealScreenIDs = [NSSet set];
    self.itemsFrozenForDesktopReveal = NO;
    self.desktopPeekUserArmed = NO;
    self.lastStableLiveWindowCount = 0;
    self.freezeLiveBaseline = 0;
    self.desktopRevealArmTime = 0;
    [self.frozenItemsByScreenID removeAllObjects];
    [self.chipScreenAffinityByWid removeAllObjects];
    [self.fullscreenHideStreaks removeAllObjects];
    [self.lastStableWindowCountByScreen removeAllObjects];
    self.stickyDisplayUntil = 0;
    self.showDesktopSessionActive = NO;
    [self.showDesktopSessionItems removeAllObjects];
    [self.workAreaEnforcer stop];
    self.workAreaEnforcer = nil;
    [self.minimizeInterceptor stop];
    self.minimizeInterceptor = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [self.audioActivity stop];
    [self.audioMute unmuteAll];
    [self.zedActivity stop];
    [self.cursorActivity stop];
    [self.monitor stop];
    for (MLTaskbarScreenBar *bar in self.bars) {
        [bar.window orderOut:nil];
        bar.window = nil;
        bar.barView = nil;
    }
    [self.bars removeAllObjects];
    [self.iconCache purge];
    [self.displayNameCache removeAllObjects];
}
- (void)clearDisplayNameCacheForIdleReclaim {
    [self.displayNameCache removeAllObjects];
}
- (void)purgeRebuildableCachesForMemoryPressure {
    /* Keep currently painted chip icons warm — full purge + reload flashes the bar. */
    NSMutableSet<NSString *> *keep = [NSMutableSet set];
    for (MLTaskbarScreenBar *bar in self.bars) {
        for (MLTaskbarItem *item in bar.barView.items) {
            if (item.path.length > 0) {
                [keep addObject:item.path];
            }
        }
        for (MLTaskbarItem *item in bar.pendingItems) {
            if (item.path.length > 0) {
                [keep addObject:item.path];
            }
        }
    }
    [self.iconCache purgeKeepingPaths:keep];
    [self.displayNameCache removeAllObjects];
}
- (void)refreshIconCachesFromApps {
    /* Soft refresh: notify Icon Services, then replace icons in place (no blank). */
    NSMutableSet<NSString *> *paths = [NSMutableSet set];
    for (MLTaskbarScreenBar *bar in self.bars) {
        for (MLTaskbarItem *item in bar.barView.items) {
            if (item.path.length > 0) {
                [paths addObject:item.path];
            }
        }
    }
    for (NSString *path in paths) {
        [[NSWorkspace sharedWorkspace] noteFileSystemChanged:path];
    }

    [self.displayNameCache removeAllObjects];
    for (MLTaskbarScreenBar *bar in self.bars) {
        [bar.barView reloadIconsFromApps];
    }
}

- (void)applyRuntimeIconForPID:(pid_t)pid
                          path:(NSString *)path
                       pngPath:(NSString *)pngPath {
    if (pngPath.length == 0 || !self.iconCache) {
        return;
    }
    NSImage *image = [[NSImage alloc] initWithContentsOfFile:pngPath];
    if (!image) {
        NSLog(@"[MeoLaunch] runtime icon load failed: %@", pngPath);
        return;
    }

    NSString *appPath = [self resolvedAppPathForPID:pid path:path];
    if (appPath.length == 0) {
        NSLog(@"[MeoLaunch] runtime icon: no path for pid %d", (int)pid);
        return;
    }

    [self.iconCache setRuntimeIcon:image forPath:appPath];
    NSLog(@"[MeoLaunch] runtime icon applied pid=%d path=%@", (int)pid, appPath);

    /* In-place repaint — do not clear layer.contents (causes a blank flash). */
    for (MLTaskbarScreenBar *bar in self.bars) {
        [bar.barView setNeedsDisplay:YES];
    }
}

- (NSString *)resolvedAppPathForPID:(pid_t)pid path:(NSString *)path {
    NSString *appPath = path.stringByStandardizingPath;
    if (appPath.length == 0 && pid > 0) {
        NSRunningApplication *app =
            [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        appPath = app.bundleURL.path.stringByStandardizingPath;
        if (appPath.length == 0) {
            appPath = app.executableURL.path.stringByStandardizingPath;
        }
    }
    return appPath;
}

- (NSString *)runtimeTitleForPath:(NSString *)path pid:(pid_t)pid {
    // Prefer per-process title so multiple windows of the same .app
    // (e.g. 小米手机) keep independent names.
    if (pid > 0) {
        NSString *byPid = self.runtimeTitlesByPid[@(pid)];
        if (byPid.length > 0) {
            return byPid;
        }
    }
    NSString *std = path.stringByStandardizingPath;
    if (std.length > 0) {
        return self.runtimeTitlesByPath[std];
    }
    return nil;
}

- (void)applyRuntimeTitleForPID:(pid_t)pid
                           path:(NSString *)path
                          title:(NSString *)title {
    [self applyRuntimeTitleForPID:pid path:path windowID:0 title:title];
}

- (void)applyRuntimeTitleForPID:(pid_t)pid
                           path:(NSString *)path
                       windowID:(CGWindowID)windowID
                          title:(NSString *)title {
    if (title.length == 0) {
        return;
    }
    NSString *appPath = [self resolvedAppPathForPID:pid path:path];
    // Only fall back to path-keyed title when PID is unknown. Path-keyed
    // titles would rewrite every chip of the same .app bundle.
    if (pid > 0) {
        self.runtimeTitlesByPid[@(pid)] = title;
    } else if (appPath.length > 0) {
        self.runtimeTitlesByPath[appPath] = title;
    }
    NSLog(@"[MeoLaunch] runtime title applied pid=%d wid=%u title=%@",
          (int)pid, (unsigned)windowID, title);

    BOOL changed = NO;
    for (MLTaskbarScreenBar *bar in self.bars) {
        for (MLTaskbarItem *item in bar.barView.items) {
            if (item.kind != MLTaskbarItemRunningWindow) {
                continue;
            }
            BOOL match = NO;
            if (windowID != 0 && item.windowID != 0) {
                match = (item.windowID == windowID);
            } else if (pid > 0) {
                match = (item.pid == pid);
            } else if (appPath.length > 0) {
                match = [item.path.stringByStandardizingPath
                    isEqualToString:appPath];
            }
            if (!match) {
                continue;
            }
            if (![item.title isEqualToString:title]) {
                item.title = title;
                changed = YES;
            }
        }
        if (changed) {
            [bar.barView setNeedsDisplay:YES];
        }
    }
}
- (void)pinsDidChange:(NSNotification *)note {
    (void)note;
    if (self.itemsFrozenForDesktopReveal) {
        return;
    }
    [self rebuildItemsImmediate:YES];
}
- (void)hideDidChange:(NSNotification *)note {
    (void)note;
    if (self.itemsFrozenForDesktopReveal) {
        return;
    }
    [self rebuildItemsImmediate:YES];
}
- (void)cornerIconsDidChange:(NSNotification *)note {
    (void)note;
    [self applyCornerIconsToBars];
    if (self.started && !self.itemsFrozenForDesktopReveal) {
        [self rebuildItemsImmediate:YES];
    }
}
- (void)audioActivityDidChange:(NSNotification *)note {
    (void)note;
    [self applyAudioBadgesFromMonitor];
}

- (void)aiActivityDidChange:(NSNotification *)note {
    (void)note;
    [self applyAIBusyBadgesFromMonitor];
}

- (void)setAudioIndicatorEnabled:(BOOL)audioIndicatorEnabled {
    if (_audioIndicatorEnabled == audioIndicatorEnabled) {
        return;
    }
    _audioIndicatorEnabled = audioIndicatorEnabled;
    if (!self.started) {
        return;
    }
    if (!_audioIndicatorEnabled) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:MLAudioActivityDidChangeNotification
                                                      object:self.audioActivity];
        [self.audioActivity stop];
        [self.audioMute unmuteAll];
        [self applyAudioBadgesFromMonitor];
        return;
    }
    if (self.audioActivity) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(audioActivityDidChange:)
                                                     name:MLAudioActivityDidChangeNotification
                                                   object:self.audioActivity];
        [self.audioActivity start];
        [self applyAudioBadgesFromMonitor];
    }
}

- (void)setAIActivityIndicatorEnabled:(BOOL)enabled {
    if (_aiActivityIndicatorEnabled == enabled) {
        return;
    }
    _aiActivityIndicatorEnabled = enabled;
    if (!self.started) {
        return;
    }
    if (!enabled) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:MLZedActivityDidChangeNotification
                                                      object:self.zedActivity];
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:MLCursorActivityDidChangeNotification
                                                      object:self.cursorActivity];
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:MLCursorTurnEndedNotification
                                                      object:self.cursorActivity];
        [self.zedActivity stop];
        [self.cursorActivity stop];
        [self applyAIBusyBadgesFromMonitor];
        return;
    }
    if (self.zedActivity) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLZedActivityDidChangeNotification
                                                   object:self.zedActivity];
        [self.zedActivity start];
    }
    if (self.cursorActivity) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLCursorActivityDidChangeNotification
                                                   object:self.cursorActivity];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(aiActivityDidChange:)
                                                     name:MLCursorTurnEndedNotification
                                                   object:self.cursorActivity];
        [self.cursorActivity start];
    }
    [self applyAIBusyBadgesFromMonitor];
}

- (void)applySearchButtonVisibilityToBars {
    for (MLTaskbarScreenBar *bar in self.bars) {
        bar.barView.showsSearchButton = self.searchButtonEnabled;
    }
}

- (void)applyCornerIconsToBars {
    NSArray<MLTaskbarCornerIcon *> *visible = self.cornerIconStore.visibleIcons ?: @[];
    NSArray<MLTaskbarCornerIcon *> *all = self.cornerIconStore.icons ?: @[];
    for (MLTaskbarScreenBar *bar in self.bars) {
        bar.barView.cornerIcons = visible;
        bar.barView.allCornerIcons = all;
    }
}

- (void)showAddCornerIconPanel {
    if (!self.cornerIconEditor && self.cornerIconStore) {
        self.cornerIconEditor = [[MLTaskbarCornerIconEditor alloc] initWithStore:self.cornerIconStore];
    }
    [self.cornerIconEditor showAddPanel];
}

- (void)setSearchButtonEnabled:(BOOL)searchButtonEnabled {
    if (_searchButtonEnabled == searchButtonEnabled) {
        return;
    }
    _searchButtonEnabled = searchButtonEnabled;
    [self applySearchButtonVisibilityToBars];
    if (self.started && !self.itemsFrozenForDesktopReveal) {
        [self rebuildItemsImmediate:YES];
    }
}

- (void)pruneActivationMRUFromSnapshot {
    MLRunningAppsSnapshot *snap = self.monitor.snapshot;
    NSMutableSet<NSNumber *> *liveWIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *livePaths = [NSMutableSet set];
    for (MLTaskbarWindowInfo *w in snap.windows ?: @[]) {
        if (w.windowID != 0) {
            [liveWIDs addObject:@(w.windowID)];
        }
        if (w.path.length > 0) {
            [livePaths addObject:w.path];
        }
    }
    for (NSString *path in snap.runningAppPaths ?: @[]) {
        if (path.length > 0) {
            [livePaths addObject:path];
        }
    }
    for (NSString *path in self.pinStore.pinnedPaths ?: @[]) {
        if (path.length > 0) {
            [livePaths addObject:path];
        }
    }
    [self.activationMRU pruneToLiveWindowIDs:liveWIDs livePaths:livePaths];
}

- (void)touchActivationMRUForWindowID:(CGWindowID)wid {
    if (wid == 0 || !self.activationMRU) {
        return;
    }
    NSString *path = nil;
    NSNumber *screenID = nil;
    for (MLTaskbarWindowInfo *w in self.monitor.snapshot.windows ?: @[]) {
        if (w.windowID == wid) {
            path = w.path;
            NSScreen *scr = [self screenForWindowBounds:w.bounds];
            if (scr) {
                screenID = [[self class] screenIDForScreen:scr];
            }
            break;
        }
    }
    if (!screenID) {
        NSNumber *aff = self.chipScreenAffinityByWid[@(wid)];
        if (aff) {
            screenID = aff;
        }
    }
    [self.activationMRU touchWindowID:wid path:path screenID:screenID];
}

- (void)touchActivationMRUForItem:(MLTaskbarItem *)item {
    if (!item || !self.activationMRU) {
        return;
    }
    NSNumber *screenID = nil;
    if (item.windowID != 0) {
        NSNumber *aff = self.chipScreenAffinityByWid[@(item.windowID)];
        if (aff) {
            screenID = aff;
        }
    }
    if (item.windowID != 0) {
        [self.activationMRU touchWindowID:item.windowID path:item.path screenID:screenID];
    } else if (item.path.length > 0) {
        [self.activationMRU touchPath:item.path screenID:screenID];
    }
}

- (void)runningDidChange:(NSNotification *)note {
    (void)note;
    [self pruneActivationMRUFromSnapshot];
    [self applyActiveHighlightImmediate];
    if (!self.itemsFrozenForDesktopReveal && [self shouldFreezeForDesktopReveal]) {
        [self freezeDesktopReveal];
    }
    [self refreshFullscreenVisibility];
    if (!self.itemsFrozenForDesktopReveal) {
        /* Debounce monitor churn so Show Desktop can freeze before chips drop. */
        [self rebuildItemsImmediate:NO];
    } else {
        [self restoreFrozenItemsOntoBars];
    }
}
- (void)frontWindowDidChange:(NSNotification *)note {
    NSNumber *widNum = note.userInfo[MLRunningAppsFrontWindowIDKey];
    CGWindowID wid = widNum.unsignedIntValue;
    [self touchActivationMRUForWindowID:wid];
    [self applyActiveHighlightForWindowID:wid];
}
- (void)frontAppDidChange:(NSNotification *)note {
    (void)note;
    [self applyActiveHighlightImmediate];
    if (!self.itemsFrozenForDesktopReveal && [self shouldFreezeForDesktopReveal]) {
        [self freezeDesktopReveal];
    }
    [self refreshFullscreenVisibility];
    if (!self.itemsFrozenForDesktopReveal) {
        [self rebuildItemsImmediate:NO];
    } else {
        [self restoreFrozenItemsOntoBars];
    }
    [self updateVisibilitySafetyTimer];
    __weak typeof(self) weakSelf = self;
    /* CG window order can lag NSWorkspace by a frame — re-paint highlight once settled. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       [weakSelf applyActiveHighlightImmediate];
                   });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self) {
                           return;
                       }
                       if (!self.itemsFrozenForDesktopReveal &&
                           [self shouldFreezeForDesktopReveal]) {
                           [self freezeDesktopReveal];
                       }
                       [self refreshFullscreenVisibility];
                       [self applyActiveHighlightImmediate];
                   });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       [weakSelf refreshFullscreenVisibility];
                   });
}
- (void)activeSpaceDidChange:(NSNotification *)note {
    (void)note;
    [self applyActiveHighlightImmediate];
    [self scheduleFullscreenVisibilityCheck];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       [weakSelf refreshFullscreenVisibility];
                   });
}
- (void)screenParamsChanged:(NSNotification *)note {
    (void)note;
    [self syncBarsToScreens];
    if (!self.itemsFrozenForDesktopReveal) {
        [self rebuildItems];
    }
}
- (void)overlayWillShow {
    /* Overlay uses NSStatusWindowLevel; taskbars stay at NSFloatingWindowLevel and
       remain visible underneath — the scrim covers them on the overlay screen. */
}
- (void)overlayDidHide {
}

@end
