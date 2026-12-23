#import "MLTaskbarController.h"

#import "MLTaskbarConstants.h"
#import "MLTaskbarScreenBar.h"
#import "MLTaskbarView.h"
#import "MLIconCache.h"
#import "MLRunningAppsMonitor.h"
#import "MLWindowCensus.h"
#import "MLTaskbarPinStore.h"
#import "MLTaskbarHideStore.h"
#import "MLTaskbarCornerIconStore.h"
#import "MLWindowSoftState.h"
#import "MLAudioActivityMonitor.h"
#import "MLZedActivityMonitor.h"
#import "MLCursorActivityMonitor.h"

#import <ApplicationServices/ApplicationServices.h>

@class MLMinimizeInterceptor;
@class MLWorkAreaEnforcer;
@class MLWindowActivationMRU;
@class MLTaskbarCornerIconEditor;

@interface MLTaskbarController ()
@property (nonatomic, strong) MLTaskbarPinStore *pinStore;
@property (nonatomic, strong) MLTaskbarHideStore *hideStore;
@property (nonatomic, strong, readwrite) MLTaskbarCornerIconStore *cornerIconStore;
@property (nonatomic, strong, readwrite) MLRunningAppsMonitor *monitor;
@property (nonatomic, strong, readwrite) MLIconCache *iconCache;
@property (nonatomic, strong, readwrite) MLWindowActivationMRU *activationMRU;
@property (nonatomic, strong) MLTaskbarCornerIconEditor *cornerIconEditor;
@property (nonatomic, strong) NSMutableArray<MLTaskbarScreenBar *> *bars;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *displayNameCache;
/** Live window titles pushed by apps (e.g. scrcpy) — key: standardized path. */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *runtimeTitlesByPath;
/** Same overrides keyed by pid (fallback when path missing). */
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSString *> *runtimeTitlesByPid;
@property (nonatomic, strong) MLMinimizeInterceptor *minimizeInterceptor;
@property (nonatomic, strong) MLZedActivityMonitor *zedActivity;
@property (nonatomic, strong) MLCursorActivityMonitor *cursorActivity;
@property (nonatomic, strong) MLWorkAreaEnforcer *workAreaEnforcer;
@property (nonatomic, strong) NSSet<NSNumber *> *fullscreenScreenIDs;
@property (nonatomic, strong) NSSet<NSNumber *> *desktopRevealScreenIDs;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *fullscreenHideStreaks;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *lastStableWindowCountByScreen;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<MLTaskbarItem *> *> *frozenItemsByScreenID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *chipScreenAffinityByWid;
@property (nonatomic, assign) BOOL itemsFrozenForDesktopReveal;
@property (nonatomic, assign) NSInteger lastStableLiveWindowCount;
@property (nonatomic, assign) NSInteger freezeLiveBaseline;
@property (nonatomic, assign) NSTimeInterval desktopRevealArmTime;
@property (nonatomic, assign) BOOL desktopPeekUserArmed;
@property (nonatomic, strong) NSTimer *itemsCommitTimer;
@property (nonatomic, assign) NSTimeInterval stickyDisplayUntil;
@property (nonatomic, assign) CGWindowID rebuildPassFrontmostWID;
@property (nonatomic, assign) BOOL rebuildPassFrontmostValid;
@property (nonatomic, assign) CGWindowID cachedTopmostUserWID;
@property (nonatomic, assign) NSTimeInterval cachedTopmostUserAt;
/** Last window raised by cycle-windows hotkey (for wrap when frontmost not on bar). */
@property (nonatomic, assign) CGWindowID cycleWindowsLastWID;
@property (nonatomic, strong) NSTimer *visibilitySafetyTimer;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL fullscreenCheckPending;
@property (nonatomic, assign) NSUInteger startupVisibilityGeneration;
/** Blocks re-entrant peek frame apply while handleDesktopPeekClick finishes. */
@property (nonatomic, assign) BOOL desktopPeekClickInProgress;
/** Test hook: counts downward peek frame commits (smoke / regression). */
@property (nonatomic, assign) NSInteger peekFrameDownApplyCount;

/**
 * Legacy Show Desktop session state (button removed). Kept so restore paths that
 * still call noteShowDesktopSessionRestoredWindowID remain safe no-ops.
 */
@property (nonatomic, assign) BOOL showDesktopSessionActive;
@property (nonatomic, strong) NSMutableArray<MLTaskbarItem *> *showDesktopSessionItems;

/** Non-nil while a chip drag session is active (blocks peek-sensitive commits). */
@property (nonatomic, assign) BOOL chipDragActive;
@property (nonatomic, weak) MLTaskbarScreenBar *chipDragSourceBar;
@property (nonatomic, assign) NSInteger chipDragSourceIndex;
@property (nonatomic, strong) MLTaskbarItem *chipDragItem;
@property (nonatomic, assign) MLTaskbarChipZone chipDragZone;
@property (nonatomic, weak) MLTaskbarScreenBar *chipDragTargetBar;
@property (nonatomic, assign) NSInteger chipDragTargetInsert;
@property (nonatomic, assign) CGFloat chipDragPlaceholderWidth;

+ (NSNumber *)screenIDForScreen:(NSScreen *)screen;

- (void)touchActivationMRUForItem:(MLTaskbarItem *)item;
- (void)touchActivationMRUForWindowID:(CGWindowID)wid;
- (NSString *)runtimeTitleForPath:(NSString *)path pid:(pid_t)pid;
- (void)pruneActivationMRUFromSnapshot;

@end
