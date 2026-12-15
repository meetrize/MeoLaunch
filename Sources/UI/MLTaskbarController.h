#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>

@class MLTaskbarPinStore;
@class MLTaskbarHideStore;
@class MLTaskbarCornerIconStore;
@class MLRunningAppsMonitor;
@class MLIconCache;
@class MLAudioActivityMonitor;
@class MLAppAudioMuteController;
@class MLWindowActivationMRU;
@class MLTaskbarItem;

@protocol MLTaskbarAppActions;

typedef NS_ENUM(NSInteger, MLWindowHideMethod);

@interface MLTaskbarController : NSObject

@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
/** About / Preferences / Quit — typically AppDelegate. */
@property (nonatomic, weak) id<MLTaskbarAppActions> appActions;
/** Optional; set before start. Drives chip audio badges (doc/19). */
@property (nonatomic, strong) MLAudioActivityMonitor *audioActivity;
/** Optional; set before start. Per-app Process Tap mute (doc/19 A2). */
@property (nonatomic, strong) MLAppAudioMuteController *audioMute;
/** When NO, stop monitor and clear mute taps (prefs). Default YES. */
@property (nonatomic, assign) BOOL audioIndicatorEnabled;
/** Show a spinner while Zed is generating or running agent tools. Default YES. */
@property (nonatomic, assign) BOOL aiActivityIndicatorEnabled;
/** Leftmost Chip Locator search button on each bar. Default YES. */
@property (nonatomic, assign) BOOL searchButtonEnabled;
/** Session-only activation MRU for Chip Locator (doc/22). */
@property (nonatomic, strong, readonly) MLWindowActivationMRU *activationMRU;
@property (nonatomic, strong, readonly) MLIconCache *iconCache;
@property (nonatomic, strong, readonly) MLRunningAppsMonitor *monitor;
@property (nonatomic, strong, readonly) MLTaskbarCornerIconStore *cornerIconStore;

- (instancetype)initWithPinStore:(MLTaskbarPinStore *)pins
                       hideStore:(MLTaskbarHideStore *)hide
                  cornerIconStore:(MLTaskbarCornerIconStore *)cornerIcons
                         monitor:(MLRunningAppsMonitor *)monitor
                       iconCache:(MLIconCache *)icons;

- (void)start;
- (void)stop;

/** Present the add-corner-icon panel (app + shortcut + click mode). */
- (void)showAddCornerIconPanel;

- (void)overlayWillShow;
- (void)overlayDidHide;

/** Idle reclaim: drop display-name strings only (icons stay warm). */
- (void)clearDisplayNameCacheForIdleReclaim;
/** Memory pressure: purge icon LRU + display names (reload on next paint). */
- (void)purgeRebuildableCachesForMemoryPressure;
/** Prefs: drop icon RAM and repaint bars so icons reload from apps. */
- (void)refreshIconCachesFromApps;

/**
 * Apply a live runtime icon (Distributed Notification from apps like scrcpy).
 * Resolves path from pid when needed, updates icon cache, repaints chips.
 */
- (void)applyRuntimeIconForPID:(pid_t)pid
                          path:(NSString *)path
                       pngPath:(NSString *)pngPath;

/**
 * Apply a live window title for taskbar chips (Distributed Notification).
 * Prefer this over process/display name when CG/AX titles are unavailable.
 * Scoped to pid (and optional windowID) so multiple instances of the same
 * .app keep independent titles.
 */
- (void)applyRuntimeTitleForPID:(pid_t)pid
                           path:(NSString *)path
                          title:(NSString *)title;

- (void)applyRuntimeTitleForPID:(pid_t)pid
                           path:(NSString *)path
                       windowID:(CGWindowID)windowID
                          title:(NSString *)title;

@end

#import "MLTaskbarController+Categories.h"
