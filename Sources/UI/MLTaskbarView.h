#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

@class MLIconCache;
@class MLTaskbarCornerIcon;
@class MLTaskbarView;

typedef NS_ENUM(NSInteger, MLTaskbarItemKind) {
    MLTaskbarItemPinnedOnly = 0,
    MLTaskbarItemRunningNoWindow,
    MLTaskbarItemRunningWindow,
};

/** Audio chrome on a chip (doc/19). None/Playing in A1; Muted in A2. */
typedef NS_ENUM(NSInteger, MLTaskbarAudioState) {
    MLTaskbarAudioNone = 0,
    MLTaskbarAudioPlaying,
    MLTaskbarAudioMuted,
};

/** Short-lived flash after Cursor (or similar) AI turn ends. */
typedef NS_ENUM(NSInteger, MLTaskbarAttention) {
    MLTaskbarAttentionNone = 0,
    MLTaskbarAttentionSuccess,
    MLTaskbarAttentionError,
};

typedef NS_ENUM(NSInteger, MLTaskbarChipZone) {
    MLTaskbarChipZoneNone = 0,
    MLTaskbarChipZonePin,
    MLTaskbarChipZoneWindow,
};

typedef NS_ENUM(NSInteger, MLTaskbarMenuAction) {
    MLTaskbarMenuActionClose = 0,
    MLTaskbarMenuActionMinimizeToggle,
    MLTaskbarMenuActionFullscreenToggle,
    MLTaskbarMenuActionPinToggle,
    MLTaskbarMenuActionHideChipToggle,
    MLTaskbarMenuActionUnhideHiddenChip,
    MLTaskbarMenuActionAudioMuteToggle,
    MLTaskbarMenuActionSearchButtonToggle,
    MLTaskbarMenuActionAddCornerIcon,
    MLTaskbarMenuActionAbout,
    MLTaskbarMenuActionPreferences,
    MLTaskbarMenuActionQuit,
};

@interface MLTaskbarItem : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) MLTaskbarItemKind kind;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, assign) BOOL minimized;
/** Frontmost on-screen window of the frontmost app. */
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) NSUInteger seenOrder;
/** Per-process audio indicator (shared across chips with same pid). */
@property (nonatomic, assign) MLTaskbarAudioState audioState;
/** AI conversation or tool execution is in progress (Zed / Cursor). */
@property (nonatomic, assign) BOOL busy;
/** Brief success/error flash after a Cursor turn ends (mutually exclusive with busy). */
@property (nonatomic, assign) MLTaskbarAttention attention;
/** Epoch seconds; attention clears when now >= this (0 = unset). */
@property (nonatomic, assign) NSTimeInterval attentionUntil;
@end

/** Live flags for context menu (read at popup time). index < 0 = empty bar. */
@interface MLTaskbarMenuFlags : NSObject
@property (nonatomic, assign) BOOL hasWindow;
/** RunningNoWindow chip — Close should quit the process. */
@property (nonatomic, assign) BOOL canQuitProcess;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, assign) BOOL fullscreen;
@property (nonatomic, assign) BOOL fullscreenSupported;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, assign) BOOL taskChipHidden;
@property (nonatomic, assign) BOOL canToggleHideChip;
/** Paths currently in the hide store (for「显示隐藏芯片」submenu). */
@property (nonatomic, copy) NSArray<NSString *> *hiddenChipPaths;
@property (nonatomic, assign) BOOL audioMuteAvailable;
@property (nonatomic, assign) BOOL audioMuted;
@end

@protocol MLTaskbarAppActions <NSObject>
- (void)taskbarShowAbout;
- (void)taskbarShowPreferences;
- (void)taskbarQuitApp;
@optional
/** Open / toggle Chip Locator panel. */
- (void)taskbarToggleChipLocator;
/** Persist + apply show/hide of the leftmost search icon. */
- (void)taskbarToggleSearchButtonVisibility;
/** Present add-corner-icon sheet / panel. */
- (void)taskbarAddCornerIcon;
@end

@protocol MLTaskbarViewDelegate <NSObject>
- (void)taskbarView:(MLTaskbarView *)view didClickItemAtIndex:(NSInteger)index;
- (void)taskbarView:(MLTaskbarView *)view
    didSelectAction:(MLTaskbarMenuAction)action
            atIndex:(NSInteger)index;
/** Unhide a path chosen from the「显示隐藏芯片」submenu. */
- (void)taskbarView:(MLTaskbarView *)view didSelectUnhidePath:(NSString *)path;
/** Fill live menu state; index < 0 means empty bar (no chip). */
- (void)taskbarView:(MLTaskbarView *)view
     menuFlags:(MLTaskbarMenuFlags *)flags
      forIndex:(NSInteger)index;

@optional
/** Return NO to keep click-only (e.g. peek freeze). */
- (BOOL)taskbarViewShouldBeginDrag:(MLTaskbarView *)view;
- (void)taskbarView:(MLTaskbarView *)view beganDragAtIndex:(NSInteger)index;
/** `screenPoint` is AppKit global (bottom-left origin). */
- (void)taskbarView:(MLTaskbarView *)view draggedToScreenPoint:(NSPoint)screenPoint;
- (void)taskbarView:(MLTaskbarView *)view
    endedDragAtScreenPoint:(NSPoint)screenPoint
                 cancelled:(BOOL)cancelled;
/** Audio badge only — must not activate / soft-min the chip. */
- (void)taskbarView:(MLTaskbarView *)view didClickAudioBadgeAtIndex:(NSInteger)index;
/** Leftmost search / Chip Locator button. */
- (void)taskbarViewDidClickSearchButton:(MLTaskbarView *)view;
/** Trailing custom corner icon (visible list index). */
- (void)taskbarView:(MLTaskbarView *)view didClickCornerIconAtIndex:(NSInteger)index;
/** Toggle visibility of a stored corner icon by id. */
- (void)taskbarView:(MLTaskbarView *)view didToggleCornerIconId:(NSString *)itemId;
/** Delete a stored corner icon by id. */
- (void)taskbarView:(MLTaskbarView *)view didDeleteCornerIconId:(NSString *)itemId;
/**
 * Finder / file-manager drag hovered a chip: activate that app immediately
 * (spring-load; not wait for mouse-up).
 */
- (void)taskbarView:(MLTaskbarView *)view didHoverFileDropAtIndex:(NSInteger)index;
/**
 * Finder / file-manager drop onto a chip: open the URLs with that app.
 * `urls` are file/directory URLs from the drag pasteboard (may be empty).
 */
- (void)taskbarView:(MLTaskbarView *)view
    didDropFileURLs:(NSArray<NSURL *> *)urls
            atIndex:(NSInteger)index;
@end

@interface MLTaskbarView : NSView

@property (nonatomic, weak) id<MLTaskbarViewDelegate> delegate;
@property (nonatomic, copy) NSArray<MLTaskbarItem *> *items;
@property (nonatomic, weak) MLIconCache *iconCache;

/**
 * Soft-refresh icons for current chips: keep prior bitmaps on screen until
 * new slim icons are ready, then a single in-place repaint (no blank flash).
 */
- (void)reloadIconsFromApps;

/** Re-evaluate the AI busy spinner / attention pulse after item flags change. */
- (void)refreshBusyAnimation;

@property (nonatomic, assign) CGFloat iconSize;
@property (nonatomic, assign) CGFloat spacing;
@property (nonatomic, assign) CGFloat barHeight;
@property (nonatomic, assign) CGFloat itemMaxWidth;
@property (nonatomic, assign) CGFloat itemMinWidth;
/** Leftmost magnifier that opens Chip Locator; default YES. */
@property (nonatomic, assign) BOOL showsSearchButton;
/**
 * Visible trailing corner icons (left→right). Drawn from the right edge inward.
 * Full store list (incl. hidden) is only needed for the context menu — pass via
 * `allCornerIcons` when building the menu.
 */
@property (nonatomic, copy) NSArray<MLTaskbarCornerIcon *> *cornerIcons;
/** All corner icons including hidden (for context menu). */
@property (nonatomic, copy) NSArray<MLTaskbarCornerIcon *> *allCornerIcons;

- (NSInteger)indexAtPoint:(NSPoint)p;
- (NSRect)rectForItemAtIndex:(NSInteger)index;
/** Hit / draw rect for audio badge; empty if none. */
- (NSRect)audioBadgeRectForItemAtIndex:(NSInteger)index;
/** Hit / draw rect for leftmost search button; empty if hidden. */
- (NSRect)searchButtonRect;
/** Hit / draw rect for visible corner icon at index; empty if out of range. */
- (NSRect)cornerIconRectAtIndex:(NSInteger)index;
/** Visible corner icon index at point, or -1. */
- (NSInteger)cornerIconIndexAtPoint:(NSPoint)p;
/** Extra leading width reserved for search chrome (0 when hidden). */
- (CGFloat)leadingChromeWidth;
/** Extra trailing width reserved for visible corner icons. */
- (CGFloat)trailingChromeWidth;

/** Leading contiguous PinnedOnly count (pin zone length). */
- (NSInteger)pinZoneCount;
- (MLTaskbarChipZone)zoneForIndex:(NSInteger)index;
- (NSInteger)zoneStartIndex:(MLTaskbarChipZone)zone;
- (NSInteger)zoneCount:(MLTaskbarChipZone)zone;

/**
 * Final absolute item index within `zone` after a same-bar move from `sourceIndex`.
 * Returns -1 when point is outside the zone / invalid.
 */
- (NSInteger)destinationIndexAtPoint:(NSPoint)p
                              inZone:(MLTaskbarChipZone)zone
                        sourceIndex:(NSInteger)sourceIndex;

/**
 * Absolute insert index on this bar for an external chip (source not in items).
 * Returns zoneStart..zoneStart+zoneCount (append = end). -1 if outside zone.
 */
- (NSInteger)externalInsertIndexAtPoint:(NSPoint)p inZone:(MLTaskbarChipZone)zone;

/** Local drag preview: source leaves a hole; others in zone shift toward `insertIndex`. */
- (void)setLocalDragPreviewSourceIndex:(NSInteger)sourceIndex
                           insertIndex:(NSInteger)insertIndex;
/** Target-bar preview while another bar owns the ghost. */
- (void)setExternalDragPreviewInZone:(MLTaskbarChipZone)zone
                         insertIndex:(NSInteger)insertIndex
                    placeholderWidth:(CGFloat)width;
- (void)clearDragPreview;

/** Tear down in-progress drag visuals (ghost + preview). */
- (void)cancelActiveDrag;

/** Width of the chip at index (for cross-bar placeholder sizing). */
- (CGFloat)widthForItemAtIndex:(NSInteger)index;

@property (nonatomic, assign, readonly, getter=isDragActive) BOOL dragActive;

@end
