#import "AppDelegate.h"

#import "MLConfigStore.h"
#import "MLAppScanWatcher.h"
#import "MLStandardEditMenu.h"
#import "MLHotKeyDisplay.h"
#import "MLAccessibilityPermission.h"
#import "MLHotCornerMonitor.h"
#import "MLHotKeyManager.h"
#import "MLLayoutStore.h"
#import "MLIdleMemoryReclaimer.h"
#import "MLMemoryStatusController.h"
#import "MLOverlayController.h"
#import "MLPrefsWindow.h"
#import "MLSystemDockHider.h"
#import "MLRunningAppsMonitor.h"
#import "MLStrings.h"
#import "MLTaskbarController.h"
#import "MLChipLocatorController.h"
#import "MLIconCache.h"
#import "MLTaskbarPinStore.h"
#import "MLTaskbarHideStore.h"
#import "MLRecentAppsStore.h"
#import "MLTaskbarCornerIconStore.h"
#import "MLTaskbarView.h"
#import "MLAudioActivityMonitor.h"
#import "MLAppAudioMuteController.h"
#import "MLCountdownStore.h"
#import "MLCountdownScheduler.h"
#import "MLCountdownEditorWindow.h"
#import "MLCountdownMenuController.h"
#import "MLCountdownStatusController.h"
#import "MLCountdownNotifier.h"

#include "ml_app_index.h"
#include "ml_layout.h"

#include <stdlib.h>
#include <string.h>

@interface AppDelegate () <MLHotCornerMonitorDelegate, MLHotKeyManagerDelegate, MLOverlayControllerDelegate, MLTaskbarAppActions, MLChipLocatorControllerDelegate, NSMenuDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenuItem *showOverlayItem;
@property (nonatomic, strong) NSMenuItem *retryHotCornerItem;
@property (nonatomic, strong) NSMenuItem *prefsItem;
@property (nonatomic, strong) NSMenuItem *addCountdownItem;
@property (nonatomic, strong) NSMenuItem *quitItem;
@property (nonatomic, strong) MLOverlayController *overlay;
@property (nonatomic, strong) MLHotCornerMonitor *hotCorner;
/** Bottom-left hot corner dedicated to Chip Locator (prefs). */
@property (nonatomic, strong) MLHotCornerMonitor *chipLocatorHotCorner;
@property (nonatomic, strong) MLHotKeyManager *hotKey;
@property (nonatomic, strong) MLConfigStore *config;
@property (nonatomic, strong) MLLayoutStore *layoutStore;
@property (nonatomic, strong) MLPrefsWindow *prefs;
@property (nonatomic, strong) MLTaskbarPinStore *taskbarPins;
@property (nonatomic, strong) MLTaskbarHideStore *taskbarHiddenChips;
@property (nonatomic, strong) MLRecentAppsStore *recentApps;
@property (nonatomic, strong) MLTaskbarCornerIconStore *taskbarCornerIcons;
@property (nonatomic, strong) MLRunningAppsMonitor *runningApps;
@property (nonatomic, strong) MLIconCache *taskbarIcons;
@property (nonatomic, strong) MLAudioActivityMonitor *audioActivity;
@property (nonatomic, strong) MLAppAudioMuteController *audioMute;
@property (nonatomic, strong) MLTaskbarController *taskbar;
@property (nonatomic, strong) MLChipLocatorController *chipLocator;
@property (nonatomic, strong) MLMemoryStatusController *memoryStatus;
@property (nonatomic, strong) MLCountdownStore *countdownStore;
@property (nonatomic, strong) MLCountdownScheduler *countdownScheduler;
@property (nonatomic, strong) MLCountdownEditorWindow *countdownEditor;
@property (nonatomic, strong) MLCountdownMenuController *countdownMenu;
@property (nonatomic, strong) MLCountdownStatusController *countdownStatus;
@property (nonatomic, strong) MLCountdownNotifier *countdownNotifier;
@property (nonatomic, strong) MLIdleMemoryReclaimer *idleMemoryReclaimer;
@property (nonatomic, strong) MLAppScanWatcher *appScanWatcher;
@property (nonatomic, assign) MLAppIndex appIndex;
@property (nonatomic, strong) NSTimer *rescanDebounceTimer;
@property (nonatomic, strong) NSTimer *scanRefreshTimer;
/** Drop stale background scans when a newer rescan started. */
@property (nonatomic, assign) NSUInteger appScanGeneration;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    self.config = [[MLConfigStore alloc] init];
    [self.config loadFromDisk];
    MLInstallStandardEditMenu();

    self.layoutStore = [[MLLayoutStore alloc] init];
    [self.layoutStore loadFromDisk];

    self.overlay = [[MLOverlayController alloc] initWithConfigStore:self.config
                                                        layoutStore:self.layoutStore];
    self.overlay.delegate = self;
    self.hotCorner = [[MLHotCornerMonitor alloc] init];
    self.hotCorner.delegate = self;
    [self.hotCorner applyConfig:self.config];
    self.chipLocatorHotCorner = [[MLHotCornerMonitor alloc] init];
    self.chipLocatorHotCorner.delegate = self;
    [self applyChipLocatorHotCornerFromConfig];

    self.hotKey = [[MLHotKeyManager alloc] init];
    self.hotKey.delegate = self;
    [self.hotKey applyConfig:self.config];
    [self.hotKey registerDefaultHotKey];

    self.taskbarPins = [[MLTaskbarPinStore alloc] init];
    [self.taskbarPins loadFromDisk];
    self.overlay.pinStore = self.taskbarPins;
    self.taskbarHiddenChips = [[MLTaskbarHideStore alloc] init];
    [self.taskbarHiddenChips loadFromDisk];
    self.recentApps = [[MLRecentAppsStore alloc] init];
    [self.recentApps loadFromDisk];
    [self.recentApps pruneMissingApps];
    [self.recentApps trimToMaxCount:self.config.overlayRecentAppsMax > 0
                                        ? self.config.overlayRecentAppsMax
                                        : 7];
    self.overlay.recentAppsStore = self.recentApps;
    self.taskbarCornerIcons = [[MLTaskbarCornerIconStore alloc] init];
    [self.taskbarCornerIcons loadFromDisk];
    self.prefs = [[MLPrefsWindow alloc] initWithConfigStore:self.config
                                                  hideStore:self.taskbarHiddenChips
                                               recentStore:self.recentApps];
    self.runningApps = [[MLRunningAppsMonitor alloc] init];
    self.taskbarIcons = [[MLIconCache alloc] init];
    self.taskbarIcons.maxEntries = 48;
    self.taskbarIcons.iconPointSize = 32.0;
    self.audioActivity = [[MLAudioActivityMonitor alloc] init];
    self.audioMute = [[MLAppAudioMuteController alloc] init];
    self.taskbar = [[MLTaskbarController alloc] initWithPinStore:self.taskbarPins
                                                       hideStore:self.taskbarHiddenChips
                                                  cornerIconStore:self.taskbarCornerIcons
                                                         monitor:self.runningApps
                                                       iconCache:self.taskbarIcons];
    self.taskbar.audioActivity = self.audioActivity;
    self.taskbar.audioMute = self.audioMute;
    self.taskbar.audioIndicatorEnabled = self.config.taskbarAudioIndicatorEnabled;
    self.taskbar.aiActivityIndicatorEnabled = self.config.taskbarAIActivityIndicatorEnabled;
    self.taskbar.searchButtonEnabled = self.config.taskbarChipLocatorButtonEnabled;
    self.taskbar.appActions = self;
    self.taskbar.enabled = self.config.taskbarEnabled;
    self.chipLocator = [[MLChipLocatorController alloc] init];
    self.chipLocator.taskbar = self.taskbar;
    self.chipLocator.config = self.config;
    self.chipLocator.delegate = self;
    [self.overlay setIconCacheMaxEntries:self.config.overlayIconCacheMax];
    [self.runningApps applyWindowPollInterval:self.config.taskbarWindowPollSeconds];
    self.memoryStatus = [[MLMemoryStatusController alloc] init];
    [self setupCountdownScheduler];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(configDidChange:)
                                                 name:MLConfigStoreDidChangeNotification
                                               object:self.config];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scanRootsDidChange:)
                                                 name:MLConfigStoreScanRootsDidChangeNotification
                                               object:self.config];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(layoutDidChange:)
                                                 name:MLLayoutStoreDidChangeNotification
                                               object:self.layoutStore];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(languageDidChange:)
                                                 name:MLLanguageDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(iconCacheRefreshRequested:)
                                                 name:MLIconCacheRefreshRequestedNotification
                                               object:nil];
    [[NSDistributedNotificationCenter defaultCenter]
        addObserver:self
           selector:@selector(taskbarRuntimeIconDidChange:)
               name:MLTaskbarRuntimeIconNotification
             object:nil
 suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

    memset(&_appIndex, 0, sizeof(_appIndex));
    [self rescanApps];
    [self setupAppScanWatcher];
    [self applyScanRefreshTimer];

    [self setupStatusItem];
    [self setupHotCornerWithAccessibility];
    [self applyChipLocatorHotCornerFromConfig];
    if (self.config.taskbarEnabled) {
        [self.taskbar start];
    }
    [self applyMemoryStatusFromConfig];
    [self applySystemDockHideFromConfig];
    [self setupIdleMemoryReclaimer];

    NSLog(@"[MeoLaunch] ready — layout + configurable scan roots + taskbar");
}

- (void)setupIdleMemoryReclaimer {
    self.idleMemoryReclaimer = [[MLIdleMemoryReclaimer alloc] init];
    __weak typeof(self) weakSelf = self;
    self.idleMemoryReclaimer.isOverlayVisible = ^BOOL {
        __strong typeof(weakSelf) self = weakSelf;
        return self && [self.overlay isVisible];
    };
    self.idleMemoryReclaimer.performReclaim = ^(BOOL underMemoryPressure) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        [self.overlay reclaimIdleCachesIfHiddenUnderPressure:underMemoryPressure];
        [self.overlay destroyWarmOverlayIfNeededForce:underMemoryPressure];
        [self.runningApps reclaimStaleSoftStateAndCachesUnderPressure:underMemoryPressure];
        if (underMemoryPressure) {
            [self.taskbar purgeRebuildableCachesForMemoryPressure];
        } else {
            [self.taskbar clearDisplayNameCacheForIdleReclaim];
        }
    };
    self.idleMemoryReclaimer.collectHeartbeat = ^NSString * {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return nil;
        }
        NSString *residence = [self.overlay overlayResidenceState] ?: @"cold";
        NSUInteger lastSeen = self.runningApps ? self.runningApps.lastSeenWindowCount : 0;
        NSUInteger soft = self.runningApps ? self.runningApps.softHiddenCount : 0;
        NSUInteger ax = self.runningApps ? self.runningApps.axWatchCount : 0;
        return [NSString stringWithFormat:@"overlay=%@ lastSeen=%lu soft=%lu axWatch=%lu",
                residence,
                (unsigned long)lastSeen,
                (unsigned long)soft,
                (unsigned long)ax];
    };
    [self.idleMemoryReclaimer start];
}

- (void)layoutDidChange:(NSNotification *)note {
    (void)note;
    [self.overlay reloadWithAppIndex:&_appIndex];
}

- (void)configDidChange:(NSNotification *)note {
    (void)note;
    [self refreshStatusMenuTitles];
    [self.hotCorner applyConfig:self.config];
    if (self.config.hotCornerEnabled &&
        self.config.hotCornerPosition != MLHotCornerPositionOff &&
        [MLHotCornerMonitor isAccessibilityTrustedPrompting:NO]) {
        [self.hotCorner start];
    } else {
        [self.hotCorner stop];
    }

    [self.hotKey applyConfig:self.config];
    [self.hotKey registerDefaultHotKey];

    [self.overlay setIconCacheMaxEntries:self.config.overlayIconCacheMax];
    [self.runningApps applyWindowPollInterval:self.config.taskbarWindowPollSeconds];
    if (self.config.taskbarEnabled) {
        self.taskbar.enabled = YES;
        self.taskbar.audioIndicatorEnabled = self.config.taskbarAudioIndicatorEnabled;
        self.taskbar.aiActivityIndicatorEnabled = self.config.taskbarAIActivityIndicatorEnabled;
        self.taskbar.searchButtonEnabled = self.config.taskbarChipLocatorButtonEnabled;
        [self.taskbar start];
    } else {
        [self.taskbar stop];
        self.taskbar.enabled = NO;
    }
    [self applyMemoryStatusFromConfig];
    [self applySystemDockHideFromConfig];
    [self applyChipLocatorHotCornerFromConfig];
    [self syncAppScanWatcherPaths];
    [self applyScanRefreshTimer];

    [self.overlay reloadWithAppIndex:&_appIndex];
    NSLog(@"[MeoLaunch] config applied live (%dx%d) taskbar=%d dockHide=%d poll=%.2f icons=%lu mem%%=%d",
          self.config.gridConfig.cols, self.config.gridConfig.rows,
          (int)self.config.taskbarEnabled,
          (int)self.config.hideSystemDock,
          self.config.taskbarWindowPollSeconds,
          (unsigned long)self.config.overlayIconCacheMax,
          (int)self.config.memoryFreeEnabled);
}

- (void)applySystemDockHideFromConfig {
    [MLSystemDockHider setSystemDockHidden:self.config.hideSystemDock];
}

- (void)applyChipLocatorHotCornerFromConfig {
    if (!self.chipLocatorHotCorner) {
        return;
    }
    BOOL on = self.config.chipLocatorHotCornerEnabled;
    MLHotCornerPosition pos = self.config.chipLocatorHotCornerPosition;
    if (pos == MLHotCornerPositionOff) {
        pos = MLHotCornerPositionBottomLeft;
    }
    self.chipLocatorHotCorner.enabled = on;
    self.chipLocatorHotCorner.position = pos;
    self.chipLocatorHotCorner.sizePt = 14.0;
    self.chipLocatorHotCorner.delayMs = 0;
    BOOL a11y = [MLHotCornerMonitor isAccessibilityTrustedPrompting:NO];
    if (on && a11y) {
        [self.chipLocatorHotCorner start];
    } else {
        [self.chipLocatorHotCorner stop];
    }
}

- (void)applyMemoryStatusFromConfig {
    if (!self.memoryStatus) {
        self.memoryStatus = [[MLMemoryStatusController alloc] init];
    }
    if (self.config.memoryFreeEnabled) {
        [self.memoryStatus startWithInterval:self.config.memoryFreeIntervalSeconds];
    } else {
        [self.memoryStatus stop];
    }
}

- (void)setupHotCornerWithAccessibility {
    BOOL trusted = [MLAccessibilityPermission isTrustedPrompting:YES];
    if (trusted && self.config.hotCornerEnabled) {
        [self.hotCorner start];
        return;
    }

    [self.hotCorner stop];
    if (!trusted) {
        [MLAccessibilityPermission showStartupGuideIfNeededWithBodyKey:@"a11y.body"];
        [MLAccessibilityPermission beginWatchingForGrant];
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(accessibilityDidBecomeTrusted:)
                                                     name:MLAccessibilityDidBecomeTrustedNotification
                                                   object:nil];
    });
}

- (void)accessibilityDidBecomeTrusted:(NSNotification *)note {
    (void)note;
    if (self.config.hotCornerEnabled && !self.hotCorner.isRunning) {
        [self.hotCorner applyConfig:self.config];
        [self.hotCorner start];
    }
    [self applyChipLocatorHotCornerFromConfig];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    (void)notification;
    if (self.config.hotCornerEnabled && [MLAccessibilityPermission isTrusted]) {
        if (!self.hotCorner.isRunning) {
            [self.hotCorner applyConfig:self.config];
            [self.hotCorner start];
        }
    }
}

- (void)scanRootsDidChange:(NSNotification *)note {
    (void)note;
    [self syncAppScanWatcherPaths];
    [self scheduleRescan];
}

- (void)setupAppScanWatcher {
    self.appScanWatcher = [[MLAppScanWatcher alloc] init];
    __weak typeof(self) weakSelf = self;
    self.appScanWatcher.onChange = ^{
        [weakSelf scheduleRescan];
    };
    [self syncAppScanWatcherPaths];
}

- (void)syncAppScanWatcherPaths {
    [self.appScanWatcher watchPaths:[self.config expandedScanRoots]];
}

- (void)applyScanRefreshTimer {
    [self.scanRefreshTimer invalidate];
    self.scanRefreshTimer = nil;
    NSInteger sec = self.config.scanRefreshSeconds;
    if (sec <= 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.scanRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)sec
                                                            repeats:YES
                                                              block:^(__unused NSTimer *timer) {
                                                                  [weakSelf scheduleRescan];
                                                              }];
}

- (void)scheduleRescan {
    [self.rescanDebounceTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.rescanDebounceTimer = [NSTimer scheduledTimerWithTimeInterval:0.4
                                                               repeats:NO
                                                                 block:^(__unused NSTimer *timer) {
                                                                     [weakSelf rescanApps];
                                                                 }];
}

- (void)rescanApps {
    NSArray<NSString *> *roots = [self.config expandedScanRoots];
    if (roots.count == 0) {
        NSMutableArray<NSString *> *fallback = [NSMutableArray array];
        for (NSString *root in [MLConfigStore builtInScanRoots]) {
            NSString *exp = [[root stringByExpandingTildeInPath] stringByStandardizingPath];
            if (exp.length > 0) {
                [fallback addObject:exp];
            }
        }
        roots = fallback;
    }

    NSArray<NSString *> *rootsCopy = [roots copy];
    NSUInteger gen = ++self.appScanGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        MLAppIndex scanned = {0};
        const char **croots = (const char **)calloc(rootsCopy.count, sizeof(char *));
        if (!croots) {
            NSLog(@"[MeoLaunch] app scan OOM");
            return;
        }
        for (NSUInteger i = 0; i < rootsCopy.count; i++) {
            croots[i] = rootsCopy[i].UTF8String;
        }
        int rc = ml_app_index_scan(&scanned, croots, rootsCopy.count);
        free(croots);
        if (rc != 0) {
            NSLog(@"[MeoLaunch] app scan failed (%d)", rc);
            ml_app_index_clear(&scanned);
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            MLAppIndex result = scanned;
            if (!self || gen != self.appScanGeneration) {
                ml_app_index_clear(&result);
                return;
            }
            ml_app_index_clear(&self->_appIndex);
            self->_appIndex = result;
            NSLog(@"[MeoLaunch] scanned %zu apps from %zu roots",
                  self->_appIndex.count, (size_t)rootsCopy.count);
            int layoutChanges = [self.layoutStore syncWithAppIndex:&self->_appIndex];
            NSLog(@"[MeoLaunch] layout sync changes=%d root=%zu",
                  layoutChanges,
                  self.layoutStore.layout ? self.layoutStore.layout->count : 0);
            [self.overlay reloadWithAppIndex:&self->_appIndex];
        });
    });
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.rescanDebounceTimer invalidate];
    self.rescanDebounceTimer = nil;
    [self.scanRefreshTimer invalidate];
    self.scanRefreshTimer = nil;
    [self.appScanWatcher stop];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [self.idleMemoryReclaimer stop];
    self.idleMemoryReclaimer = nil;
    [self.memoryStatus stop];
    [self.countdownScheduler stop];
    self.countdownScheduler = nil;
    [self.countdownStatus stop];
    self.countdownStatus = nil;
    [self.taskbar stop];
    [self.hotKey unregisterAll];
    [self.hotCorner stop];
    ml_app_index_clear(&_appIndex);
}

- (void)setupCountdownScheduler {
    self.countdownStore = [[MLCountdownStore alloc] init];
    [self.countdownStore loadFromDisk];
    self.countdownScheduler = [[MLCountdownScheduler alloc] initWithStore:self.countdownStore];
    self.countdownNotifier = [[MLCountdownNotifier alloc] initWithStore:self.countdownStore];
    __weak typeof(self) weakSelf = self;
    self.countdownScheduler.onNeedsNotify = ^(MLCountdownItem *item, NSDate *occurrenceDueAt) {
        __strong typeof(weakSelf) self = weakSelf;
        [self.countdownNotifier notifyItem:item occurrenceDueAt:occurrenceDueAt];
    };
    [self.countdownScheduler start];
    [self.countdownScheduler processDueEvents];
    self.countdownEditor = [[MLCountdownEditorWindow alloc] initWithStore:self.countdownStore];
    self.countdownMenu = [[MLCountdownMenuController alloc] initWithStore:self.countdownStore
                                                                   editor:self.countdownEditor];
    self.countdownStatus = [[MLCountdownStatusController alloc] initWithStore:self.countdownStore];
}

- (void)setupStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    if (button) {
        NSImage *icon = [NSImage imageNamed:@"MenuBarIcon"];
        if (!icon) {
            NSString *path = [[NSBundle mainBundle] pathForResource:@"MenuBarIcon" ofType:@"png"];
            if (path) {
                icon = [[NSImage alloc] initWithContentsOfFile:path];
            }
        }
        if (icon) {
            icon.size = NSMakeSize(18, 18);
            icon.template = YES;
            button.image = icon;
            button.imagePosition = NSImageOnly;
        } else {
            button.title = @"ML";
        }
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"MeoLaunch"];
    self.showOverlayItem = [[NSMenuItem alloc] initWithTitle:@""
                                                      action:@selector(toggleOverlay)
                                               keyEquivalent:@""];
    self.retryHotCornerItem = [[NSMenuItem alloc] initWithTitle:@""
                                                         action:@selector(retryHotCorner:)
                                                  keyEquivalent:@""];
    self.prefsItem = [[NSMenuItem alloc] initWithTitle:@""
                                                action:@selector(showPrefs:)
                                         keyEquivalent:@","];
    self.addCountdownItem = [[NSMenuItem alloc] initWithTitle:@""
                                                       action:@selector(showAddCountdown:)
                                                keyEquivalent:@""];
    self.quitItem = [[NSMenuItem alloc] initWithTitle:@""
                                               action:@selector(quit:)
                                        keyEquivalent:@"q"];
    [menu addItem:self.showOverlayItem];
    [menu addItem:self.retryHotCornerItem];
    [menu addItem:self.prefsItem];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:self.addCountdownItem];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:self.quitItem];
    menu.delegate = self;
    self.countdownMenu.addCountdownItem = self.addCountdownItem;
    self.countdownMenu.quitItem = self.quitItem;
    self.statusItem.menu = menu;
    self.countdownStatus.sharedMenu = menu;
    [self.countdownStatus start];
    [self refreshStatusMenuTitles];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != self.statusItem.menu) {
        return;
    }
    [self.countdownMenu rebuildSectionInMenu:menu];
    [self refreshStatusMenuTitles];
}

- (void)showAddCountdown:(id)sender {
    (void)sender;
    [self.countdownEditor showNew];
}

- (void)refreshStatusMenuTitles {
    self.showOverlayItem.title = [MLStrings t:@"menu.show_overlay"];
    self.retryHotCornerItem.title = [MLStrings t:@"menu.retry_hot_corner"];
    self.prefsItem.title = [MLStrings t:@"menu.preferences"];
    self.addCountdownItem.title = [MLStrings t:@"menu.add_countdown"];
    self.quitItem.title = [MLStrings t:@"menu.quit"];
    if (self.statusItem.button) {
        NSString *tip = [MLStrings t:@"menu.tooltip"];
        NSString *hk = [MLHotKeyDisplay displayStringFromConfig:self.config];
        if (self.config.hotkeyEnabled && hk.length > 0 && ![hk isEqualToString:@"—"]) {
            tip = [NSString stringWithFormat:@"%@ (%@)", tip, hk];
        }
        self.statusItem.button.toolTip = tip;
    }
}

- (void)languageDidChange:(NSNotification *)note {
    (void)note;
    [self refreshStatusMenuTitles];
    /* Refresh free-memory tooltip language if visible. */
    if (self.config.memoryFreeEnabled) {
        [self.memoryStatus startWithInterval:self.config.memoryFreeIntervalSeconds];
    }
    [self.countdownStatus refresh];
}

- (void)showOverlay:(id)sender {
    (void)sender;
    /* Pick up apps installed since last scan without blocking show. */
    [self scheduleRescan];
    /* Defer until status-item menu finishes dismissing — otherwise the
       borderless overlay can fail to become key/visible. */
    const MLAppIndex *index = &_appIndex;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        [self.overlay reloadWithAppIndex:index];
        [self.overlay show];
    });
}

- (void)toggleOverlay {
    if ([self.overlay isVisible]) {
        [self.overlay hide];
        return;
    }
    [self showOverlay:nil];
}

- (void)retryHotCorner:(id)sender {
    (void)sender;
    [MLAccessibilityPermission resetStartupGuideFlag];
    [self setupHotCornerWithAccessibility];
}

- (void)showPrefs:(id)sender {
    (void)sender;
    [self.prefs show];
}

- (void)overlayControllerDidRequestPreferences:(MLOverlayController *)controller {
    (void)controller;
    [self showPrefs:nil];
}

- (void)overlayControllerWillShow:(MLOverlayController *)controller {
    (void)controller;
    [self.runningApps setOverlayVisible:YES];
    [self.taskbar overlayWillShow];
}

- (void)overlayControllerDidHide:(MLOverlayController *)controller {
    (void)controller;
    [self.runningApps setOverlayVisible:NO];
    [self.taskbar overlayDidHide];
}

- (void)overlayControllerDidRequestAppRescan:(MLOverlayController *)controller {
    (void)controller;
    [self rescanApps];
}

- (void)iconCacheRefreshRequested:(NSNotification *)note {
    (void)note;
    /* Nudge first — taskbar/overlay reloads must not race before this. */
    for (NSString *root in [self.config expandedScanRoots]) {
        if (root.length > 0) {
            [[NSWorkspace sharedWorkspace] noteFileSystemChanged:root];
        }
    }
    [self.overlay refreshIconCachesFromApps];
    [self.taskbar refreshIconCachesFromApps];
    NSLog(@"[MeoLaunch] Icon caches refreshed from prefs");
}

- (void)taskbarRuntimeIconDidChange:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    if (![info isKindOfClass:[NSDictionary class]]) {
        return;
    }
    pid_t pid = 0;
    id pidVal = info[@"pid"];
    if ([pidVal respondsToSelector:@selector(intValue)]) {
        pid = (pid_t)[pidVal intValue];
    }
    NSString *pngPath = info[@"pngPath"];
    NSString *path = info[@"path"];
    NSString *title = info[@"title"];
    CGWindowID windowID = 0;
    id widVal = info[@"windowID"];
    if ([widVal respondsToSelector:@selector(unsignedIntValue)]) {
        windowID = (CGWindowID)[widVal unsignedIntValue];
    }
    if (pngPath && ![pngPath isKindOfClass:[NSString class]]) {
        pngPath = nil;
    }
    if (path && ![path isKindOfClass:[NSString class]]) {
        path = nil;
    }
    if (title && ![title isKindOfClass:[NSString class]]) {
        title = nil;
    }
    if (pngPath.length == 0 && title.length == 0) {
        return;
    }
    /* Deliver on main — distributed notifications may arrive off-main. */
    dispatch_async(dispatch_get_main_queue(), ^{
        if (pngPath.length > 0) {
            [self.taskbar applyRuntimeIconForPID:pid path:path pngPath:pngPath];
        }
        if (title.length > 0) {
            [self.taskbar applyRuntimeTitleForPID:pid
                                            path:path
                                        windowID:windowID
                                           title:title];
        }
    });
}

- (void)quit:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

- (void)taskbarShowAbout {
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *name = bundle.infoDictionary[@"CFBundleName"] ?: @"MeoLaunch";
    NSString *shortV = bundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"—";
    NSString *build = bundle.infoDictionary[@"CFBundleVersion"] ?: @"—";
    NSString *body = [NSString stringWithFormat:[MLStrings t:@"taskbar.about.body"], shortV, build];

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = name;
    alert.informativeText = body;
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"OK"];
    NSImage *icon = [NSApp applicationIconImage];
    if (icon) {
        alert.icon = icon;
    }
    [alert runModal];
}

- (void)taskbarShowPreferences {
    [self showPrefs:nil];
}

- (void)taskbarQuitApp {
    [self quit:nil];
}

- (void)taskbarToggleChipLocator {
    [self.chipLocator toggle];
}

- (void)taskbarToggleSearchButtonVisibility {
    [self.config updateTaskbarChipLocatorButtonEnabled:!self.config.taskbarChipLocatorButtonEnabled];
}

- (void)taskbarAddCornerIcon {
    [self.taskbar showAddCornerIconPanel];
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    (void)app;
    return NO;
}

#pragma mark - MLHotCornerMonitorDelegate

- (void)hotCornerMonitor:(MLHotCornerMonitor *)monitor proximityActive:(BOOL)active {
    /* Only Overlay hot corner drives main-thread yield for running-apps scan. */
    if (monitor == self.chipLocatorHotCorner) {
        return;
    }
    [self.runningApps setHotCornerProximityActive:active];
}

- (void)hotCornerMonitorDidTrigger:(MLHotCornerMonitor *)monitor {
    if (monitor == self.chipLocatorHotCorner) {
        [self.chipLocator toggle];
        return;
    }
    if ([self.overlay isVisible]) {
        [self.overlay hide];
        return;
    }
    /* Critical path only — rescan/deferred chrome on next turn (Z3). */
    [self.overlay showCritical];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || ![self.overlay isVisible]) {
            return;
        }
        [self.overlay showDeferredChrome];
        [self scheduleRescan];
    });
}

#pragma mark - MLHotKeyManagerDelegate

- (void)hotKeyManager:(MLHotKeyManager *)manager didFireAction:(MLHotKeyAction)action {
    (void)manager;
    if (action == MLHotKeyActionChipLocator) {
        [self.chipLocator toggle];
        return;
    }
    if (action == MLHotKeyActionCycleWindows) {
        [self.taskbar cycleRunningWindowsOnScreenUnderMouse];
        return;
    }
    NSLog(@"[MeoLaunch] hotkey toggle (%@)", [MLHotKeyDisplay displayStringFromConfig:self.config]);
    /* Carbon handler already bounced to main. Same show path as hot corner. */
    if ([self.chipLocator isVisible]) {
        [self.chipLocator hide];
    }
    if ([self.overlay isVisible]) {
        [self.overlay hide];
        return;
    }
    [self.overlay showCritical];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || ![self.overlay isVisible]) {
            return;
        }
        [self.overlay showDeferredChrome];
        [self scheduleRescan];
    });
}

#pragma mark - MLChipLocatorControllerDelegate

- (void)chipLocatorControllerWillShow:(MLChipLocatorController *)controller {
    (void)controller;
    if ([self.overlay isVisible]) {
        [self.overlay hide];
    }
}

@end
