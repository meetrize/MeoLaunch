#import <Cocoa/Cocoa.h>

#import "MLStrings.h"

#include "ml_grid.h"

typedef NS_ENUM(NSInteger, MLHotCornerPosition) {
    MLHotCornerPositionOff = 0,
    MLHotCornerPositionTopLeft,
    MLHotCornerPositionTopRight,
    MLHotCornerPositionBottomLeft,
    MLHotCornerPositionBottomRight,
};

/** Where the overlay appears when multiple displays are connected. */
typedef NS_ENUM(NSInteger, MLOverlayScreenMode) {
    MLOverlayScreenModeMouse = 0, /* screen under mouse (default) */
    MLOverlayScreenModeMain,      /* NSScreen.mainScreen */
    MLOverlayScreenModeFixed,     /* ui.overlay_screen_id */
};

FOUNDATION_EXPORT NSNotificationName const MLConfigStoreDidChangeNotification;
/** Posted when scan.roots extras change, or when an explicit rescan is requested. */
FOUNDATION_EXPORT NSNotificationName const MLConfigStoreScanRootsDidChangeNotification;

@interface MLConfigStore : NSObject

@property (nonatomic, assign, readonly) MLGridConfig gridConfig;
@property (nonatomic, assign, readonly) BOOL showLabels;

@property (nonatomic, assign, readonly) BOOL hotCornerEnabled;
@property (nonatomic, assign, readonly) MLHotCornerPosition hotCornerPosition;
@property (nonatomic, assign, readonly) CGFloat hotCornerSizePt;
@property (nonatomic, assign, readonly) NSInteger hotCornerDelayMs;

@property (nonatomic, assign, readonly) BOOL hotkeyEnabled;
@property (nonatomic, assign, readonly) NSInteger hotkeyKeyCode;
@property (nonatomic, assign, readonly) BOOL hotkeyOption;
@property (nonatomic, assign, readonly) BOOL hotkeyCommand;
@property (nonatomic, assign, readonly) BOOL hotkeyControl;
@property (nonatomic, assign, readonly) BOOL hotkeyShift;

/** Chip Locator panel shortcut (doc/22); default ⌃⌘Space. */
@property (nonatomic, assign, readonly) BOOL chipLocatorHotkeyEnabled;
@property (nonatomic, assign, readonly) NSInteger chipLocatorHotkeyKeyCode;
@property (nonatomic, assign, readonly) BOOL chipLocatorHotkeyOption;
@property (nonatomic, assign, readonly) BOOL chipLocatorHotkeyCommand;
@property (nonatomic, assign, readonly) BOOL chipLocatorHotkeyControl;
@property (nonatomic, assign, readonly) BOOL chipLocatorHotkeyShift;

/** Cycle open windows on the screen under the mouse; default ⌘⇧⌥6. */
@property (nonatomic, assign, readonly) BOOL cycleWindowsHotkeyEnabled;
@property (nonatomic, assign, readonly) NSInteger cycleWindowsHotkeyKeyCode;
@property (nonatomic, assign, readonly) BOOL cycleWindowsHotkeyOption;
@property (nonatomic, assign, readonly) BOOL cycleWindowsHotkeyCommand;
@property (nonatomic, assign, readonly) BOOL cycleWindowsHotkeyControl;
@property (nonatomic, assign, readonly) BOOL cycleWindowsHotkeyShift;

@property (nonatomic, assign, readonly) CGFloat wheelThreshold;
@property (nonatomic, assign, readonly) NSInteger fadeMs;
@property (nonatomic, assign, readonly) CGFloat overlayOpacity; /* 0…1 scrim alpha, default 0.55 */
@property (nonatomic, assign, readonly) BOOL overlayBlur; /* blur desktop behind overlay */
@property (nonatomic, assign, readonly) MLOverlayScreenMode overlayScreenMode; /* default mouse */
@property (nonatomic, assign, readonly) uint32_t overlayScreenID; /* NSScreenNumber when mode=fixed */
@property (nonatomic, assign, readonly) MLLanguage language; /* ui.language: en | zh */

/// Full scan root list as stored (may contain ~). Built-ins first, then extras.
@property (nonatomic, copy, readonly) NSArray<NSString *> *scanRoots;
@property (nonatomic, assign, readonly) NSInteger scanRefreshSeconds;

/** Taskbar / performance (P2). */
@property (nonatomic, assign, readonly) BOOL taskbarEnabled;
/**
 * Suppress macOS Dock edge reveal (autohide + long delay). Default NO.
 * ⌥⌘D still toggles the Dock explicitly.
 */
@property (nonatomic, assign, readonly) BOOL hideSystemDock;
/** Show sound indicator + mute on taskbar chips (doc/19); default YES. */
@property (nonatomic, assign, readonly) BOOL taskbarAudioIndicatorEnabled;
/** Show a spinner while Zed is generating or running agent tools; default YES. */
@property (nonatomic, assign, readonly) BOOL taskbarAIActivityIndicatorEnabled;
/** Leftmost Chip Locator search button on the taskbar; default YES. */
@property (nonatomic, assign, readonly) BOOL taskbarChipLocatorButtonEnabled;
/**
 * Open Chip Locator when the pointer enters a screen hot corner.
 * Default NO. Independent of Overlay hot corner.
 */
@property (nonatomic, assign, readonly) BOOL chipLocatorHotCornerEnabled;
/** Which corner opens Chip Locator when enabled; default bottom_left. */
@property (nonatomic, assign, readonly) MLHotCornerPosition chipLocatorHotCornerPosition;
/** Rightmost Show Desktop button on the taskbar; default YES. */
@property (nonatomic, assign, readonly) BOOL taskbarShowDesktopButtonEnabled;
@property (nonatomic, assign, readonly) NSTimeInterval taskbarWindowPollSeconds; /* default 1.0 */
@property (nonatomic, assign, readonly) NSUInteger overlayIconCacheMax; /* default 128 */

/** Overlay strip: recently opened apps (from Overlay launches only). Default YES. */
@property (nonatomic, assign, readonly) BOOL overlayRecentAppsEnabled;
/** Max icons in the recent strip (5…10). Default 7. */
@property (nonatomic, assign, readonly) NSUInteger overlayRecentAppsMax;

/** Menu bar free-memory % (doc/13). */
@property (nonatomic, assign, readonly) BOOL memoryFreeEnabled; /* default NO */
@property (nonatomic, assign, readonly) NSTimeInterval memoryFreeIntervalSeconds; /* default 2.0 */

+ (NSURL *)configFileURL;
+ (NSArray<NSString *> *)builtInScanRoots;
/** Screen containing the mouse pointer (fallback: main / first). */
+ (NSScreen *)screenUnderMouse;

- (void)loadDefaults;
- (BOOL)loadFromDisk;
- (BOOL)saveToDisk;

- (void)updateGridCols:(int)cols rows:(int)rows;
- (void)updateGridIconSize:(float)iconSize; /* 0 = auto */
- (void)updateOverlayOpacity:(CGFloat)opacity;
- (void)updateOverlayScreenMode:(MLOverlayScreenMode)mode screenID:(uint32_t)screenID;
- (void)updateHotCornerEnabled:(BOOL)enabled
                      position:(MLHotCornerPosition)position
                        sizePt:(CGFloat)sizePt
                       delayMs:(NSInteger)delayMs;
- (void)updateHotkeyEnabled:(BOOL)enabled
                    keyCode:(NSInteger)keyCode
                     option:(BOOL)option
                    command:(BOOL)command
                    control:(BOOL)control
                      shift:(BOOL)shift;
- (void)updateChipLocatorHotkeyEnabled:(BOOL)enabled
                               keyCode:(NSInteger)keyCode
                                option:(BOOL)option
                               command:(BOOL)command
                               control:(BOOL)control
                                 shift:(BOOL)shift;
- (void)updateCycleWindowsHotkeyEnabled:(BOOL)enabled
                                keyCode:(NSInteger)keyCode
                                 option:(BOOL)option
                                command:(BOOL)command
                                control:(BOOL)control
                                  shift:(BOOL)shift;
- (void)updateLanguage:(MLLanguage)language;

/** Resolve preferred overlay screen; falls back to main / first if fixed ID missing. */
- (NSScreen *)resolvedOverlayScreen;

- (void)updateTaskbarEnabled:(BOOL)enabled;
- (void)updateHideSystemDock:(BOOL)hidden;
- (void)updateTaskbarAudioIndicatorEnabled:(BOOL)enabled;
- (void)updateTaskbarAIActivityIndicatorEnabled:(BOOL)enabled;
- (void)updateTaskbarChipLocatorButtonEnabled:(BOOL)enabled;
- (void)updateChipLocatorHotCornerEnabled:(BOOL)enabled
                                 position:(MLHotCornerPosition)position;
- (void)updateTaskbarShowDesktopButtonEnabled:(BOOL)enabled;
- (void)updateTaskbarWindowPollSeconds:(NSTimeInterval)seconds;
- (void)updateOverlayIconCacheMax:(NSUInteger)maxEntries;
- (void)updateOverlayRecentAppsEnabled:(BOOL)enabled;
- (void)updateOverlayRecentAppsMax:(NSUInteger)maxCount;
- (void)updateMemoryFreeEnabled:(BOOL)enabled;
- (void)updateMemoryFreeIntervalSeconds:(NSTimeInterval)seconds;

/// Extra roots only (after built-ins). Normalized absolute-or-~ paths.
- (NSArray<NSString *> *)scanExtraRoots;
- (void)setScanExtraRoots:(NSArray<NSString *> *)extras;
- (BOOL)addScanExtraRoot:(NSString *)path; /* NO if duplicate / empty */
- (void)removeScanExtraRootAtIndex:(NSInteger)index;

/// Expanded for filesystem scan (tilde resolved).
- (NSArray<NSString *> *)expandedScanRoots;

- (void)requestAppRescan; /* notify AppDelegate to rescan without changing roots */
- (void)scheduleSave; /* debounce 300ms */

@end
