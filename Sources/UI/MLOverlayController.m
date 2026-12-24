#import "MLOverlayController.h"

#import "MLAppLauncher.h"
#import "MLAppUninstaller.h"
#import "MLConfigStore.h"
#import "MLDismissBackgroundView.h"
#import "MLGridView.h"
#import "MLIconCache.h"
#import "MLLayoutStore.h"
#import "MLGhostPanelProbe.h"
#import "MLOverlayWindow.h"
#import "MLPageIndicator.h"
#import "MLRecentAppsStore.h"
#import "MLRecentAppsStripView.h"
#import "MLSearchField.h"
#import "MLStrings.h"
#import "MLTaskbarPinStore.h"
#import "NSTextField+MLEditing.h"

#include "ml_filter.h"
#include "ml_layout.h"

#include <mach/mach.h>
#include <malloc/malloc.h>
#include <stdlib.h>
#include <ctype.h>
#include <string.h>

#import <QuartzCore/QuartzCore.h>

@interface MLOverlayController () <MLGridViewDelegate, MLPageIndicatorDelegate, MLDismissBackgroundViewDelegate, NSTextFieldDelegate, MLSearchFieldSettingsDelegate, MLRecentAppsStripViewDelegate>
@property (nonatomic, weak) MLConfigStore *config;
@property (nonatomic, weak) MLLayoutStore *layoutStore;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSVisualEffectView *blurView;
@property (nonatomic, strong) NSView *tintView;
@property (nonatomic, strong) MLDismissBackgroundView *dismissBackground;
@property (nonatomic, strong) MLGridView *gridView;
@property (nonatomic, strong) MLSearchField *searchField;
@property (nonatomic, strong) MLRecentAppsStripView *recentStrip;
@property (nonatomic, strong) MLPageIndicator *pageIndicator;
@property (nonatomic, strong) MLIconCache *iconCache;
@property (nonatomic, strong) NSTextField *folderTitleField;
@property (nonatomic, copy) NSString *openFolderId;
@property (nonatomic, assign) BOOL focusFolderTitleOnEnter;
/** When YES, keep/restore search field first-responder across layout/reload. */
@property (nonatomic, assign) BOOL prefersSearchFocus;
/** After layoutChrome for this show — safe to focus without a misplaced editor. */
@property (nonatomic, assign) BOOL searchFocusArmed;
@property (nonatomic, assign) const MLAppIndex *appIndex;
@property (nonatomic, assign) uint32_t *filterIndices;
@property (nonatomic, assign) size_t filterCapacity;
@property (nonatomic, assign) size_t filterCount;
@property (nonatomic, strong) id escapeMonitor;
/** Dismiss when clicking another screen (other apps → global; our taskbar etc. → local). */
@property (nonatomic, strong) id outsideClickLocalMonitor;
@property (nonatomic, strong) id outsideClickGlobalMonitor;
@property (nonatomic, assign, readwrite) BOOL visible;
@property (nonatomic, assign) BOOL animating;
@property (nonatomic, assign) NSUInteger showGeneration;
@property (nonatomic, assign) NSUInteger iconPurgeGeneration;
@property (nonatomic, strong) NSRunningApplication *previousApp;
@property (nonatomic, strong) NSTimer *searchDebounceTimer;
/** Periodic scan for orphan AppKit chrome (ghost panel under search). */
@property (nonatomic, strong) NSTimer *chromeWatchdogTimer;
/** Layer host for launch/pulse — keeps contentView non-layer-backed. */
@property (nonatomic, strong) NSView *animationHost;
@property (nonatomic, assign) NSUInteger chromeAnomalyCount;
/** When the overlay was last parked warm (orderOut, window kept). */
@property (nonatomic, strong) NSDate *lastParkedAt;
/** Bumped to cancel post-focus chrome scrub bursts. */
@property (nonatomic, assign) NSUInteger chromeScrubGeneration;
@end

/** Idle park → cold destroy (M1.1: 3 min slim warm). */
static const NSTimeInterval kMLOverlayWarmIdleDestroySeconds = 3.0 * 60.0;
/**
 * L0 Hot RAM purge while window stays warm (S1: 45s).
 * L1 disk thumbnails remain for fast reopen.
 */
static const NSTimeInterval kMLOverlayIconRAMPurgeSeconds = 45.0;

/** Lets clicks fall through to the dismiss catcher below. */
@interface MLPassthroughTintView : NSView
@end

@implementation MLPassthroughTintView
- (NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}
@end

/** Layer-backed host for transient CALayer animations; never intercepts hits. */
@interface MLAnimationHostView : NSView
@end

@implementation MLAnimationHostView
- (NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}
@end

/** Leftover picker for uninstall NSAlert accessoryView (select-all + checkboxes). */
@interface MLUninstallLeftoverAccessory : NSView
@property (nonatomic, strong) NSArray<NSString *> *paths;
@property (nonatomic, strong) NSMutableArray<NSButton *> *itemButtons;
@property (nonatomic, strong) NSButton *selectAllButton;
- (instancetype)initWithPaths:(NSArray<NSString *> *)paths selectAllTitle:(NSString *)selectAllTitle;
- (NSArray<NSString *> *)selectedPaths;
@end

@implementation MLUninstallLeftoverAccessory

- (BOOL)isFlipped {
    return YES;
}

- (instancetype)initWithPaths:(NSArray<NSString *> *)paths selectAllTitle:(NSString *)selectAllTitle {
    CGFloat width = 440.0;
    CGFloat rowH = 22.0;
    CGFloat selectH = 26.0;
    NSUInteger visibleRows = MIN((NSUInteger)8, MAX((NSUInteger)1, paths.count));
    CGFloat scrollH = (CGFloat)visibleRows * rowH + 6.0;
    CGFloat totalH = selectH + 6.0 + scrollH;
    self = [super initWithFrame:NSMakeRect(0, 0, width, totalH)];
    if (!self) {
        return nil;
    }
    _paths = [paths copy] ?: @[];
    _itemButtons = [NSMutableArray array];

    NSButton *selectAll = [[NSButton alloc] initWithFrame:NSMakeRect(4, 0, width - 8.0, selectH)];
    selectAll.buttonType = NSButtonTypeSwitch;
    selectAll.title = selectAllTitle ?: @"Select All";
    selectAll.state = NSControlStateValueOff;
    selectAll.allowsMixedState = YES;
    selectAll.target = self;
    selectAll.action = @selector(selectAllToggled:);
    [self addSubview:selectAll];
    _selectAllButton = selectAll;

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, selectH + 4.0, width, scrollH)];
    scroll.hasVerticalScroller = (paths.count > 8);
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    scroll.drawsBackground = YES;

    CGFloat docH = MAX(scrollH, (CGFloat)paths.count * rowH + 8.0);
    NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width - 18.0, docH)];
    /* Document view: AppKit origin bottom-left; stack from top. */
    CGFloat y = docH - rowH - 4.0;
    NSString *home = NSHomeDirectory();
    for (NSString *left in paths) {
        NSString *title = left;
        if ([title hasPrefix:home]) {
            title = [@"~" stringByAppendingString:[title substringFromIndex:home.length]];
        }
        NSButton *cb = [[NSButton alloc] initWithFrame:NSMakeRect(6, y, width - 36.0, rowH)];
        cb.buttonType = NSButtonTypeSwitch;
        cb.title = title;
        cb.state = NSControlStateValueOff;
        cb.toolTip = left;
        cb.target = self;
        cb.action = @selector(itemToggled:);
        [doc addSubview:cb];
        [_itemButtons addObject:cb];
        y -= rowH;
    }
    scroll.documentView = doc;
    [self addSubview:scroll];
    return self;
}

- (void)selectAllToggled:(NSButton *)sender {
    NSControlStateValue state = sender.state;
    if (state == NSControlStateValueMixed) {
        state = NSControlStateValueOn;
        sender.state = state;
    }
    for (NSButton *b in self.itemButtons) {
        b.state = state;
    }
}

- (void)itemToggled:(id)sender {
    (void)sender;
    NSUInteger on = 0;
    for (NSButton *b in self.itemButtons) {
        if (b.state == NSControlStateValueOn) {
            on += 1;
        }
    }
    if (on == 0) {
        self.selectAllButton.state = NSControlStateValueOff;
    } else if (on == self.itemButtons.count) {
        self.selectAllButton.state = NSControlStateValueOn;
    } else {
        self.selectAllButton.state = NSControlStateValueMixed;
    }
}

- (NSArray<NSString *> *)selectedPaths {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.itemButtons.count && i < self.paths.count; i++) {
        if (self.itemButtons[i].state == NSControlStateValueOn) {
            [out addObject:self.paths[i]];
        }
    }
    return out;
}

@end

/** Minimum area (pt²) for a contentView subview to count as a "ghost panel".
 * Search-bar-sized (~420×40) is ~16k; also catch smaller flashes (~1200). */
static const CGFloat kMLChromeGhostMinArea = 1200.0;

@implementation MLOverlayController

static void MLLogMemory(NSString *tag, NSUInteger iconCount) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    if (kr != KERN_SUCCESS) {
        return;
    }
    double mb = (double)info.phys_footprint / (1024.0 * 1024.0);
    NSLog(@"[MeoLaunch] mem %@ phys_footprint=%.1fMB icons=%lu",
          tag, mb, (unsigned long)iconCount);
}

- (instancetype)initWithConfigStore:(MLConfigStore *)config
                        layoutStore:(MLLayoutStore *)layoutStore {
    self = [super init];
    if (self) {
        _config = config;
        _layoutStore = layoutStore;
        _visible = NO;
        _animating = NO;
        _iconCache = [[MLIconCache alloc] init];
        /* S1: ~page×2 Slim icons (current + neighbor); prefs may raise. */
        _iconCache.maxEntries = 64;
        _iconCache.diskCacheEnabled = YES;
        _iconCache.diskCacheMaxEntries = 256;
        _appIndex = NULL;
        _filterIndices = NULL;
        _filterCapacity = 0;
        _filterCount = 0;
        [MLGhostPanelProbe install];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(configDidChange:)
                                                     name:MLConfigStoreDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(recentAppsDidChange:)
                                                     name:MLRecentAppsDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(screenParamsChanged:)
                                                     name:NSApplicationDidChangeScreenParametersNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self removeEscapeMonitor];
    [self removeOutsideClickMonitors];
    free(_filterIndices);
    _filterIndices = NULL;
}

- (NSScreen *)preferredScreen {
    NSScreen *screen = [self.config resolvedOverlayScreen];
    if (screen) {
        return screen;
    }
    return [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
}

- (void)applyPreferredScreenFrame {
    if (!self.window) {
        return;
    }
    NSScreen *screen = [self preferredScreen];
    if (!screen) {
        return;
    }
    NSRect frame = screen.frame;
    if (NSEqualRects(self.window.frame, frame)) {
        return;
    }
    [self.window setFrame:frame display:YES];
    [self layoutChrome];
}

- (void)configDidChange:(NSNotification *)note {
    (void)note;
    if (self.recentAppsStore) {
        [self.recentAppsStore trimToMaxCount:[self recentAppsCapacity]];
    }
    if (!self.visible) {
        return;
    }
    [self applyPreferredScreenFrame];
    [self applyBackdropAppearance];
    [self refreshRecentStrip];
}

- (void)recentAppsDidChange:(NSNotification *)note {
    (void)note;
    if (!self.visible) {
        return;
    }
    [self refreshRecentStrip];
}

- (void)screenParamsChanged:(NSNotification *)note {
    (void)note;
    if (!self.visible) {
        return;
    }
    [self applyPreferredScreenFrame];
}

- (void)ensureFilterCapacity:(size_t)need {
    if (need <= self.filterCapacity) {
        return;
    }
    uint32_t *nbuf = (uint32_t *)realloc(self.filterIndices, need * sizeof(uint32_t));
    if (!nbuf) {
        return;
    }
    self.filterIndices = nbuf;
    self.filterCapacity = need;
}

- (void)syncPageIndicator {
    if (!self.gridView || !self.pageIndicator) {
        return;
    }
    NSInteger pages = [self.gridView pageCount];
    NSInteger page = self.gridView.currentPage;
    [self.pageIndicator updateWithPage:page pageCount:pages];
}

- (BOOL)queryIsEmpty:(NSString *)query {
    if (query.length == 0) {
        return YES;
    }
    const char *q = query.UTF8String ?: "";
    for (size_t i = 0; q[i] != '\0'; i++) {
        if (!isspace((unsigned char)q[i])) {
            return NO;
        }
    }
    return YES;
}

- (void)applyFilterWithQuery:(NSString *)query {
    [self applyFilterWithQuery:query preservePage:NO];
}

- (void)applyFilterWithQuery:(NSString *)query preservePage:(BOOL)preservePage {
    if (!self.gridView) {
        return;
    }
    NSInteger page = preservePage ? self.gridView.currentPage : 0;
    NSInteger sel = preservePage ? self.gridView.selectedVisibleIndex : -1;

    if (!self.appIndex) {
        self.filterCount = 0;
        self.gridView.layout = NULL;
        self.gridView.visibleIndices = NULL;
        self.gridView.visibleCount = 0;
        [self.gridView goToPage:0];
        [self.gridView reloadData];
        [self syncPageIndicator];
        return;
    }

    size_t need = self.appIndex->count > 0 ? self.appIndex->count : 1;
    [self ensureFilterCapacity:need];
    if (!self.filterIndices && self.appIndex->count > 0) {
        return;
    }

    BOOL empty = [self queryIsEmpty:query];
    self.gridView.appIndex = self.appIndex;
    self.gridView.wheelThreshold = self.config.wheelThreshold > 0 ? self.config.wheelThreshold : 8.0;

    if (self.openFolderId.length > 0 && empty) {
        /* Inside a folder: show folder apps only (no nested layout chrome). */
        MLLayoutFolder *folder = ml_layout_folder_by_id(self.layoutStore.layout, self.openFolderId.UTF8String);
        size_t n = 0;
        self.gridView.layout = NULL;
        if (folder && self.filterIndices) {
            for (size_t i = 0; i < folder->count && n < self.filterCapacity; i++) {
                const char *path = folder->items[i].path;
                if (!path) {
                    continue;
                }
                for (size_t a = 0; a < self.appIndex->count; a++) {
                    if (self.appIndex->items[a].path && strcmp(self.appIndex->items[a].path, path) == 0) {
                        self.filterIndices[n++] = (uint32_t)a;
                        break;
                    }
                }
            }
        }
        self.filterCount = n;
        self.gridView.visibleIndices = self.filterIndices;
        self.gridView.visibleCount = self.filterCount;
        self.gridView.allowsExtractOnDragOutside = YES;
        [self updateFolderTitleField];
        self.folderTitleField.hidden = NO;
    } else if (empty && self.layoutStore.layout) {
        /* Browse: root nodes (apps + folders) */
        if (self.openFolderId.length > 0) {
            [self commitFolderTitleIfNeeded];
        }
        self.openFolderId = nil;
        self.folderTitleField.hidden = YES;
        self.gridView.layout = self.layoutStore.layout;
        self.gridView.visibleIndices = NULL;
        self.gridView.visibleCount = 0;
        self.gridView.allowsExtractOnDragOutside = NO;
        self.filterCount = self.layoutStore.layout->count;
    } else {
        /* Search: flat apps */
        if (self.openFolderId.length > 0) {
            [self commitFolderTitleIfNeeded];
        }
        self.openFolderId = nil;
        self.folderTitleField.hidden = YES;
        self.gridView.layout = NULL;
        self.gridView.allowsExtractOnDragOutside = NO;
        size_t n = 0;
        if (self.appIndex->count > 0 && self.filterIndices) {
            n = ml_filter_apply(self.appIndex,
                                query.UTF8String ?: "",
                                self.filterIndices,
                                self.filterCapacity);
        }
        self.filterCount = n;
        self.gridView.visibleIndices = self.filterIndices;
        self.gridView.visibleCount = self.filterCount;
    }

    if (!preservePage) {
        [self.gridView clearSelection];
    }
    [self.gridView goToPage:page];
    if (preservePage && sel >= 0) {
        self.gridView.selectedVisibleIndex = sel;
    }
    [self.gridView reloadData];
    [self syncPageIndicator];
    [self refreshRecentStrip];

    if (self.focusFolderTitleOnEnter && !self.folderTitleField.hidden) {
        self.focusFolderTitleOnEnter = NO;
        self.prefersSearchFocus = NO;
        [self.window makeFirstResponder:self.folderTitleField];
        [self.folderTitleField selectText:nil];
    } else if (self.visible && self.prefersSearchFocus && [self.searchField currentEditor] == nil) {
        /* Do not re-focus while already editing — breaks field-editor binding / filter. */
        [self focusSearchField];
    }

    NSLog(@"[MeoLaunch] %@ \"%@\" -> %zu (pages=%ld folder=%@)",
          empty ? (self.openFolderId ? @"folder" : @"layout") : @"filter",
          query ?: @"",
          self.filterCount,
          (long)[self.gridView pageCount],
          self.openFolderId ?: @"-");
}

- (void)updateFolderTitleField {
    if (!self.openFolderId.length || !self.layoutStore.layout) {
        return;
    }
    MLLayoutFolder *folder = ml_layout_folder_by_id(self.layoutStore.layout, self.openFolderId.UTF8String);
    NSString *name = @"";
    if (folder && folder->name) {
        name = [NSString stringWithUTF8String:folder->name];
    }
    if (name.length == 0) {
        name = @"文件夹";
    }
    self.folderTitleField.stringValue = name;
}

- (void)reloadWithAppIndex:(const MLAppIndex *)index {
    self.appIndex = index;
    [self applyBackdropAppearance];
    if (self.gridView) {
        NSInteger page = self.gridView.currentPage;
        self.gridView.gridConfig = self.config.gridConfig;
        [self applyFilterWithQuery:self.searchField.stringValue ?: @""];
        [self.gridView goToPage:page];
        [self syncPageIndicator];
    }
}

- (void)applyBackdropAppearance {
    if (!self.window) {
        return;
    }

    BOOL blur = self.config.overlayBlur;
    CGFloat opacity = self.config.overlayOpacity;
    if (opacity < 0.0) opacity = 0.0;
    if (opacity > 1.0) opacity = 1.0;

    if (self.blurView) {
        self.blurView.hidden = !blur;
    }
    if (self.tintView) {
        self.tintView.hidden = NO;
    }

    if (blur) {
        self.window.backgroundColor = [NSColor clearColor];
        if (self.tintView.layer) {
            self.tintView.layer.backgroundColor =
                [[NSColor blackColor] colorWithAlphaComponent:opacity].CGColor;
        }
        /* Only keep the expensive material live while overlay is showing. */
        if (self.blurView) {
            self.blurView.state = self.visible ? NSVisualEffectStateActive
                                              : NSVisualEffectStateInactive;
        }
    } else {
        self.window.backgroundColor =
            [[NSColor blackColor] colorWithAlphaComponent:opacity];
        if (self.tintView.layer) {
            self.tintView.layer.backgroundColor = [NSColor clearColor].CGColor;
        }
        if (self.blurView) {
            self.blurView.state = NSVisualEffectStateInactive;
        }
    }
}

/** Warm park: drop VisualEffect entirely (Inactive still retains material cost). */
- (void)stripWarmBlurView {
    NSVisualEffectView *blur = self.blurView;
    if (!blur) {
        return;
    }
    blur.state = NSVisualEffectStateInactive;
    [blur removeFromSuperview];
    self.blurView = nil;
    MLLogMemory(@"hide-strip-blur", self.iconCache.cachedCount);
}

/** Recreate fullscreen blur under existing warm chrome (contentView bottom). */
- (void)ensureBlurViewAttached {
    if (!self.window || self.blurView) {
        return;
    }
    if (!self.config.overlayBlur) {
        return;
    }
    NSView *content = self.window.contentView;
    if (!content) {
        return;
    }
    NSVisualEffectView *blur = [[NSVisualEffectView alloc] initWithFrame:content.bounds];
    blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    blur.material = NSVisualEffectMaterialFullScreenUI;
    blur.state = NSVisualEffectStateActive;
    blur.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    blur.identifier = @"ml.blur";
    NSView *first = content.subviews.firstObject;
    if (first) {
        [content addSubview:blur positioned:NSWindowBelow relativeTo:first];
    } else {
        [content addSubview:blur];
    }
    self.blurView = blur;
}

/** Drop fullscreen Overlay window + icon bitmaps (Cold path / pressure / idle timeout).
 * Must not [NSWindow close] with releasedWhenClosed while AppKit animations/autoreleases
 * still hold the window — that caused EXC_BAD_ACCESS in objc_release on hide. */
- (void)destroyOverlayWindow {
    self.lastParkedAt = nil;
    [self cancelDelayedIconPurge];
    [self.searchDebounceTimer invalidate];
    self.searchDebounceTimer = nil;

    /* Invalidate in-flight icon callbacks before tearing down the grid. */
    [self.iconCache purge];
    [self releaseFilterBuffer];

    NSWindow *w = self.window;
    if (!w) {
        return;
    }

    [w makeFirstResponder:nil];
    [w endEditingFor:nil];
    [w orderOut:nil];
    w.alphaValue = 1.0;

    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:NSWindowDidBecomeKeyNotification
                                                  object:w];

    /* Detach expensive blur first; keep strong locals so hierarchy release is orderly. */
    NSVisualEffectView *blur = self.blurView;
    blur.state = NSVisualEffectStateInactive;
    [blur removeFromSuperview];
    self.blurView = nil;

    [self.gridView clearFolderCompositeCache];
    self.gridView.iconCache = nil;
    [self.gridView removeFromSuperview];
    self.gridView = nil;

    [self.tintView removeFromSuperview];
    self.tintView = nil;
    [self.dismissBackground removeFromSuperview];
    self.dismissBackground = nil;
    [self.searchField removeFromSuperview];
    self.searchField = nil;
    [self.recentStrip removeFromSuperview];
    self.recentStrip = nil;
    [self.folderTitleField removeFromSuperview];
    self.folderTitleField = nil;
    [self.pageIndicator removeFromSuperview];
    self.pageIndicator = nil;
    [self.animationHost removeFromSuperview];
    self.animationHost = nil;
    [self stopChromeWatchdog];

    [MLGhostPanelProbe detach];

    /* Replace content view after children are gone. Do NOT close/releasedWhenClosed. */
    self.window = nil;
    w.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
    w = nil;

    /* Drain autorelease then ask libmalloc to return free pages (best-effort). */
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            malloc_zone_pressure_relief(NULL, 0);
        }
        NSUInteger icons = weakSelf.iconCache.cachedCount;
        MLLogMemory(@"hide-relieved", icons);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           if (!weakSelf || weakSelf.visible) {
                               return;
                           }
                           malloc_zone_pressure_relief(NULL, 0);
                           MLLogMemory(@"hide-relieved+0.5s", weakSelf.iconCache.cachedCount);
                       });
    });
}

- (void)layoutChrome {
    if (!self.window) {
        return;
    }
    NSView *content = self.window.contentView;
    NSRect bounds = content.bounds;
    CGFloat searchW = 420.0;
    CGFloat searchH = 40.0;
    /* Sit below the (covered) menu-bar band with a little breathing room */
    CGFloat topPad = 52.0;
    /* Extra bottom inset so page dots clear Dock / third-party taskbars */
    CGFloat bottomPad = 72.0;
    CGFloat searchGap = 20.0;

    /* Pin search bar near the top (non-flipped contentView). */
    self.searchField.frame = NSMakeRect((NSWidth(bounds) - searchW) * 0.5,
                                        NSHeight(bounds) - topPad - searchH,
                                        searchW,
                                        searchH);
    self.searchField.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin;
    self.searchField.hidden = NO;
    [self.searchField setEnabled:YES];

    CGFloat belowSearch = searchGap;
    if (self.folderTitleField && !self.folderTitleField.hidden) {
        CGFloat titleH = 28.0;
        CGFloat titleW = 320.0;
        self.folderTitleField.frame = NSMakeRect((NSWidth(bounds) - titleW) * 0.5,
                                                 NSHeight(bounds) - topPad - searchH - 12.0 - titleH,
                                                 titleW,
                                                 titleH);
        self.folderTitleField.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin;
        if (self.folderTitleField.superview != content) {
            [content addSubview:self.folderTitleField positioned:NSWindowAbove relativeTo:self.searchField];
        }
        belowSearch = 12.0 + titleH + searchGap;
    } else if (self.folderTitleField.superview) {
        if ([self.folderTitleField currentEditor]) {
            [self.window endEditingFor:self.folderTitleField];
        }
        [self.folderTitleField removeFromSuperview];
    }

    BOOL showRecent = [self shouldShowRecentStrip];
    CGFloat recentH = showRecent ? [MLRecentAppsStripView preferredHeight] : 0.0;
    CGFloat recentGap = showRecent ? 10.0 : 0.0;
    if (self.recentStrip) {
        if (showRecent) {
            CGFloat recentY = NSHeight(bounds) - topPad - searchH - belowSearch - recentH;
            /* Non-flipped contentView: origin bottom-left. */
            self.recentStrip.frame = NSMakeRect(0, recentY, NSWidth(bounds), recentH);
            self.recentStrip.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
            self.recentStrip.hidden = NO;
            if (self.recentStrip.superview != content) {
                [content addSubview:self.recentStrip positioned:NSWindowAbove relativeTo:self.searchField];
            }
        } else {
            self.recentStrip.hidden = YES;
        }
    }

    CGFloat gridTop = topPad + searchH + belowSearch + recentH + recentGap;
    self.gridView.frame = NSMakeRect(0,
                                     bottomPad,
                                     NSWidth(bounds),
                                     MAX(0, NSHeight(bounds) - gridTop - bottomPad));
    self.gridView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    CGFloat indW = MIN(420.0, NSWidth(bounds) - 40.0);
    CGFloat indH = 28.0;
    CGFloat indBottom = 44.0; /* lift above taskbar */
    self.pageIndicator.frame = NSMakeRect((NSWidth(bounds) - indW) * 0.5, indBottom, indW, indH);
    self.pageIndicator.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMaxYMargin;

    self.blurView.frame = bounds;
    self.blurView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.tintView.frame = bounds;
    self.tintView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.dismissBackground.frame = bounds;
    self.dismissBackground.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    if (self.animationHost) {
        self.animationHost.frame = bounds;
        self.animationHost.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }

    /*
     * Re-addSubview: while a field editor is live ends editing (caret flash → blur).
     * Only reorder the stack when search/folder title are not being edited.
     * Chrome sanitize always runs — including while editing — so orphan field-editor
     * chrome cannot survive for the whole session (ghost panel under search).
     */
    BOOL textEditing = [self.searchField currentEditor] != nil ||
                       [self.folderTitleField currentEditor] != nil;
    if (!textEditing) {
        [content addSubview:self.blurView positioned:NSWindowBelow relativeTo:self.dismissBackground];
        [content addSubview:self.tintView positioned:NSWindowAbove relativeTo:self.blurView];
        [content addSubview:self.dismissBackground positioned:NSWindowBelow relativeTo:self.gridView];
        [content addSubview:self.pageIndicator positioned:NSWindowAbove relativeTo:self.gridView];
        [content addSubview:self.searchField positioned:NSWindowAbove relativeTo:self.pageIndicator];
        if (self.recentStrip && !self.recentStrip.hidden) {
            [content addSubview:self.recentStrip positioned:NSWindowAbove relativeTo:self.searchField];
        }
        if (self.folderTitleField && !self.folderTitleField.hidden) {
            [content addSubview:self.folderTitleField positioned:NSWindowAbove relativeTo:self.searchField];
        }
        if (self.animationHost) {
            [content addSubview:self.animationHost positioned:NSWindowAbove relativeTo:nil];
        }
        [self sanitizeOverlayChrome:@"layoutChrome"];
    } else {
        /* While typing: only fit focus chrome — full sanitize can disturb the field editor. */
        [self.searchField ml_fitFocusChromeInPlace];
        [self.searchField ml_purgeStaleFocusChrome];
    }
    [self syncPageIndicator];
}

- (void)ensureWindow {
    [MLGhostPanelProbe install];
    if (self.window) {
        return;
    }

    NSScreen *screen = [self preferredScreen];
    /* Full frame covers the menu bar; window level is raised above it in ensureWindow. */
    NSRect frame = screen ? screen.frame : NSMakeRect(0, 0, 800, 600);

    NSWindow *w = [[MLOverlayWindow alloc] initWithContentRect:frame
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered
                                                         defer:NO];
    w.opaque = NO;
    w.backgroundColor = [NSColor clearColor];
    /* Above menu bar so the scrim covers the system status area */
    w.level = NSStatusWindowLevel;
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;
    w.ignoresMouseEvents = NO;
    w.releasedWhenClosed = NO;
    w.alphaValue = 1.0;
    w.acceptsMouseMovedEvents = YES;

    NSView *content = w.contentView;

    self.blurView = [[NSVisualEffectView alloc] initWithFrame:content.bounds];
    self.blurView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.blurView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    self.blurView.material = NSVisualEffectMaterialFullScreenUI;
    self.blurView.state = NSVisualEffectStateActive;
    self.blurView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.blurView.identifier = @"ml.blur";
    [content addSubview:self.blurView];

    self.tintView = [[MLPassthroughTintView alloc] initWithFrame:content.bounds];
    self.tintView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.tintView.wantsLayer = YES;
    self.tintView.identifier = @"ml.tint";
    self.tintView.layer.backgroundColor =
        [[NSColor blackColor] colorWithAlphaComponent:self.config.overlayOpacity].CGColor;
    [content addSubview:self.tintView];

    self.dismissBackground = [[MLDismissBackgroundView alloc] initWithFrame:content.bounds];
    self.dismissBackground.delegate = self;
    self.dismissBackground.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.dismissBackground.identifier = @"ml.dismiss";
    [content addSubview:self.dismissBackground];

    self.gridView = [[MLGridView alloc] initWithFrame:content.bounds];
    self.gridView.delegate = self;
    self.gridView.iconCache = self.iconCache;
    self.gridView.gridConfig = self.config.gridConfig;
    self.gridView.appIndex = self.appIndex;
    self.gridView.currentPage = 0;
    self.gridView.wheelThreshold = self.config.wheelThreshold > 0 ? self.config.wheelThreshold : 8.0;
    self.gridView.identifier = @"ml.grid";
    [content addSubview:self.gridView];

    self.searchField = [[MLSearchField alloc] initWithFrame:NSMakeRect(0, 0, 420, 40)];
    self.searchField.delegate = self;
    self.searchField.settingsDelegate = self;
    self.searchField.identifier = @"ml.search";
    [content addSubview:self.searchField];

    self.recentStrip = [[MLRecentAppsStripView alloc] initWithFrame:NSMakeRect(0, 0, 100, 80)];
    self.recentStrip.delegate = self;
    self.recentStrip.iconCache = self.iconCache;
    self.recentStrip.identifier = @"ml.recent";
    self.recentStrip.hidden = YES;
    [content addSubview:self.recentStrip];

    /* Dedicated layer host — never set contentView.wantsLayer (breaks VisualEffect + editors). */
    MLAnimationHostView *animHost = [[MLAnimationHostView alloc] initWithFrame:content.bounds];
    animHost.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    animHost.identifier = @"ml.animationHost";
    animHost.wantsLayer = YES;
    animHost.layer.backgroundColor = [NSColor clearColor].CGColor;
    self.animationHost = animHost;
    [content addSubview:animHost];

    self.folderTitleField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 28)];
    self.folderTitleField.bezeled = NO;
    self.folderTitleField.bordered = NO;
    self.folderTitleField.drawsBackground = NO;
    self.folderTitleField.editable = YES;
    self.folderTitleField.selectable = YES;
    self.folderTitleField.alignment = NSTextAlignmentCenter;
    self.folderTitleField.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    self.folderTitleField.textColor = [NSColor whiteColor];
    self.folderTitleField.focusRingType = NSFocusRingTypeNone;
    self.folderTitleField.delegate = self;
    self.folderTitleField.hidden = YES;
    self.folderTitleField.identifier = @"ml.folderTitle";
    /* Added to hierarchy only while editing a folder title (see layoutChrome). */

    self.pageIndicator = [[MLPageIndicator alloc] initWithFrame:NSMakeRect(0, 0, 200, 16)];
    self.pageIndicator.delegate = self;
    self.pageIndicator.identifier = @"ml.page";
    [content addSubview:self.pageIndicator];

    self.window = w;
    if ([w isKindOfClass:[MLOverlayWindow class]]) {
        [(MLOverlayWindow *)w ml_setHostSearchField:self.searchField titleField:self.folderTitleField];
        [(MLOverlayWindow *)w ml_styledFieldEditor];
    }
    [MLGhostPanelProbe attachOverlayWindow:w searchField:self.searchField];
    [MLGhostPanelProbe dumpSnapshot:@"ensureWindow"];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(overlayWindowDidBecomeKey:)
                                                 name:NSWindowDidBecomeKeyNotification
                                               object:w];
    [self applyBackdropAppearance];
    [self layoutChrome];
}

- (BOOL)isOverlayTextInputFirstResponder {
    NSResponder *fr = self.window.firstResponder;
    if (fr == self.searchField || fr == self.folderTitleField) {
        return YES;
    }
    if ([fr isKindOfClass:[NSTextView class]]) {
        id delegate = ((NSTextView *)fr).delegate;
        return delegate == self.searchField || delegate == self.folderTitleField;
    }
    return NO;
}

- (BOOL)ml_isConfiguredHotKeyEvent:(NSEvent *)event {
    if (!self.config || !self.config.hotkeyEnabled) {
        return NO;
    }
    if ((NSInteger)event.keyCode != self.config.hotkeyKeyCode) {
        return NO;
    }
    NSEventModifierFlags mask = NSEventModifierFlagShift | NSEventModifierFlagControl |
                                NSEventModifierFlagOption | NSEventModifierFlagCommand;
    NSEventModifierFlags got = event.modifierFlags & mask;
    NSEventModifierFlags want = 0;
    if (self.config.hotkeyOption) {
        want |= NSEventModifierFlagOption;
    }
    if (self.config.hotkeyCommand) {
        want |= NSEventModifierFlagCommand;
    }
    if (self.config.hotkeyControl) {
        want |= NSEventModifierFlagControl;
    }
    if (self.config.hotkeyShift) {
        want |= NSEventModifierFlagShift;
    }
    if (want == 0) {
        want = NSEventModifierFlagOption;
    }
    return got == want;
}

- (void)installEscapeMonitor {
    if (self.escapeMonitor) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.escapeMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                               handler:^NSEvent *(NSEvent *event) {
                                                                   __strong typeof(weakSelf) self = weakSelf;
                                                                   if (!self) {
                                                                       return event;
                                                                   }
                                                                   /* Carbon already toggles overlay; do not deliver Option+Space to the editor. */
                                                                   if ([self ml_isConfiguredHotKeyEvent:event]) {
                                                                       return nil;
                                                                   }
                                                                   if (event.keyCode == 53) {
                                                                       if ([self isOverlayTextInputFirstResponder]) {
                                                                           [self handleEscape];
                                                                           return nil;
                                                                       }
                                                                       [self handleEscape];
                                                                       return nil;
                                                                   }
                                                                   if ([self isOverlayTextInputFirstResponder]) {
                                                                       return event;
                                                                   }
                                                                   if (event.keyCode == 116) {
                                                                       [self.gridView nudgePage:-1];
                                                                       return nil;
                                                                   }
                                                                   if (event.keyCode == 121) {
                                                                       [self.gridView nudgePage:1];
                                                                       return nil;
                                                                   }
                                                                   return event;
                                                               }];
}

- (void)removeEscapeMonitor {
    if (self.escapeMonitor) {
        [NSEvent removeMonitor:self.escapeMonitor];
        self.escapeMonitor = nil;
    }
}

- (BOOL)shouldDismissForOutsideScreenClick {
    if (!self.visible || !self.window) {
        return NO;
    }
    NSPoint p = [NSEvent mouseLocation];
    /* Overlay fills one screen; any click outside that frame is on another display. */
    return !NSPointInRect(p, self.window.frame);
}

- (void)handleOutsideScreenClick {
    if (![self shouldDismissForOutsideScreenClick]) {
        return;
    }
    [self hide];
}

- (void)installOutsideClickMonitors {
    if (self.outsideClickLocalMonitor || self.outsideClickGlobalMonitor) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSEventMask mask = NSEventMaskLeftMouseDown;
    self.outsideClickLocalMonitor =
        [NSEvent addLocalMonitorForEventsMatchingMask:mask
                                              handler:^NSEvent *(NSEvent *event) {
                                                  (void)event;
                                                  [weakSelf handleOutsideScreenClick];
                                                  return event;
                                              }];
    self.outsideClickGlobalMonitor =
        [NSEvent addGlobalMonitorForEventsMatchingMask:mask
                                               handler:^(NSEvent *event) {
                                                   (void)event;
                                                   [weakSelf handleOutsideScreenClick];
                                               }];
}

- (void)removeOutsideClickMonitors {
    if (self.outsideClickLocalMonitor) {
        [NSEvent removeMonitor:self.outsideClickLocalMonitor];
        self.outsideClickLocalMonitor = nil;
    }
    if (self.outsideClickGlobalMonitor) {
        [NSEvent removeMonitor:self.outsideClickGlobalMonitor];
        self.outsideClickGlobalMonitor = nil;
    }
}

- (void)handleEscape {
    if (self.openFolderId.length > 0) {
        [self exitFolderSavingTitle:YES];
        return;
    }
    if (self.gridView.selectedVisibleIndex >= 0 &&
        self.window.firstResponder == self.gridView) {
        [self.gridView clearSelection];
        [self focusSearchField];
        return;
    }
    NSString *q = self.searchField.stringValue ?: @"";
    if (q.length > 0) {
        self.searchField.stringValue = @"";
        [self applyFilterWithQuery:@""];
        [self focusSearchField];
        return;
    }
    [self hide];
}

- (void)commitFolderTitleIfNeeded {
    if (!self.openFolderId.length || !self.folderTitleField) {
        return;
    }
    NSString *name = self.folderTitleField.stringValue ?: @"";
    if ([name isEqualToString:@"文件夹"]) {
        name = @"";
    }
    [self.layoutStore renameFolderId:self.openFolderId name:name];
}

- (void)exitFolderSavingTitle:(BOOL)save {
    if (save) {
        [self commitFolderTitleIfNeeded];
    }
    [self dismissFieldEditors];
    self.openFolderId = nil;
    self.focusFolderTitleOnEnter = NO;
    self.folderTitleField.hidden = YES;
    [self applyFilterWithQuery:@""];
    [self focusSearchField];
}

- (void)enterFolderId:(NSString *)folderId focusTitle:(BOOL)focusTitle {
    if (folderId.length == 0) {
        return;
    }
    self.searchField.stringValue = @"";
    self.openFolderId = folderId;
    self.focusFolderTitleOnEnter = focusTitle;
    if (focusTitle) {
        self.prefersSearchFocus = NO;
    }
    [self applyFilterWithQuery:@""];
}

- (void)focusGridSelectingFirst {
    if ([self.gridView visibleItemCount] == 0) {
        return;
    }
    self.prefersSearchFocus = NO;
    [self.gridView selectFirstVisibleItem];
    [self.window makeFirstResponder:self.gridView];
}

- (NSTimeInterval)fadeDuration {
    NSInteger ms = self.config.fadeMs;
    if (ms <= 0) {
        return 0;
    }
    return (NSTimeInterval)ms / 1000.0;
}

- (BOOL)isKnownOverlayChromeView:(NSView *)view {
    return view == self.blurView ||
           view == self.tintView ||
           view == self.dismissBackground ||
           view == self.gridView ||
           view == self.searchField ||
           view == self.recentStrip ||
           view == self.folderTitleField ||
           view == self.pageIndicator ||
           view == self.animationHost;
}

- (NSText *)liveSearchEditor {
    return self.visible ? [self.searchField currentEditor] : nil;
}

- (NSText *)liveTitleEditor {
    return self.visible ? [self.folderTitleField currentEditor] : nil;
}

- (BOOL)isLiveFieldEditorView:(NSView *)view {
    NSString *cls = NSStringFromClass(view.class);
    if ([cls isEqualToString:@"_NSKeyboardFocusClipView"] ||
        [cls isEqualToString:@"NSTextIndicatorOverlay"] ||
        [cls isEqualToString:@"NSTextInsertionIndicator"]) {
        return YES;
    }
    NSText *searchEditor = [self liveSearchEditor];
    NSText *titleEditor = [self liveTitleEditor];
    if (view == (id)searchEditor || view == (id)titleEditor) {
        return YES;
    }
    /* Scroll/clip wrappers that only host the live editor. */
    if ([view isKindOfClass:[NSScrollView class]]) {
        NSView *doc = ((NSScrollView *)view).documentView;
        return doc == (id)searchEditor || doc == (id)titleEditor;
    }
    if ([view isKindOfClass:[NSClipView class]]) {
        NSView *doc = ((NSClipView *)view).documentView;
        return doc == (id)searchEditor || doc == (id)titleEditor;
    }
    /* currentEditor can briefly be nil while firstResponder is still the field /
     * its editor — do not treat that NSTextView as an orphan. */
    NSResponder *fr = self.window.firstResponder;
    if (view == (id)fr) {
        return YES;
    }
    if ([view isKindOfClass:[NSTextView class]] &&
        ((NSTextView *)view).isFieldEditor &&
        (fr == self.searchField || fr == self.folderTitleField ||
         fr == (id)searchEditor || fr == (id)titleEditor)) {
        return YES;
    }
    if ([self.window isKindOfClass:[MLOverlayWindow class]]) {
        NSTextView *owned = [(MLOverlayWindow *)self.window ml_ownedFieldEditorIfAny];
        if (owned && (view == owned ||
                      ([view isKindOfClass:[NSScrollView class]] &&
                       ((NSScrollView *)view).documentView == owned))) {
            return YES;
        }
    }
    return NO;
}

- (void)logChromeAnomaly:(NSString *)reason view:(NSView *)view {
    self.chromeAnomalyCount += 1;
    NSMutableString *chain = [NSMutableString string];
    for (NSView *v = view; v; v = v.superview) {
        if (chain.length) {
            [chain appendString:@" ← "];
        }
        [chain appendFormat:@"%@%@", NSStringFromClass(v.class), NSStringFromRect(v.frame)];
    }
    NSResponder *fr = self.window.firstResponder;
    NSLog(@"[MeoLaunch][ChromeAnomaly] #%lu reason=%@ class=%@ frame=%@ hidden=%d alpha=%.2f "
          @"editingSearch=%d editingTitle=%d firstResponder=%@ prefersSearchFocus=%d chain=%@\n  stack:\n  %@",
          (unsigned long)self.chromeAnomalyCount,
          reason,
          NSStringFromClass(view.class),
          NSStringFromRect(view.frame),
          view.hidden ? 1 : 0,
          view.alphaValue,
          [self liveSearchEditor] != nil,
          [self liveTitleEditor] != nil,
          fr ? NSStringFromClass(fr.class) : @"(nil)",
          self.prefersSearchFocus ? 1 : 0,
          chain,
          [[NSThread callStackSymbols] componentsJoinedByString:@"\n  "]);
    if ([reason rangeOfString:@"editor-frame"].location == NSNotFound) {
        [MLGhostPanelProbe dumpSnapshot:[NSString stringWithFormat:@"anomaly-%@", reason]];
    }

    /* Also dump sibling inventory once so Console.app captures the full picture. */
    NSView *content = self.window.contentView;
    if (!content) {
        return;
    }
    NSMutableArray<NSString *> *subs = [NSMutableArray array];
    for (NSView *sub in content.subviews) {
        [subs addObject:[NSString stringWithFormat:@"%@%@",
                         NSStringFromClass(sub.class), NSStringFromRect(sub.frame)]];
    }
    NSLog(@"[MeoLaunch][ChromeAnomaly] contentView.subviews=%@", [subs componentsJoinedByString:@", "]);

    /* Cross-window check: IME / system panels live outside our contentView. */
    for (NSWindow *w in [NSApp windows]) {
        if (w == self.window || ![w isVisible]) {
            continue;
        }
        if (w.level < self.window.level) {
            continue;
        }
        NSLog(@"[MeoLaunch][ChromeAnomaly] otherWindow class=%@ level=%ld frame=%@ title=%@",
              NSStringFromClass(w.class),
              (long)w.level,
              NSStringFromRect(w.frame),
              w.title ?: @"");
    }
}

- (void)styleFieldEditor:(NSText *)editor {
    if (![editor isKindOfClass:[NSTextView class]]) {
        return;
    }
    if ([self.window isKindOfClass:[MLOverlayWindow class]]) {
        [(MLOverlayWindow *)self.window ml_restyleFieldEditor];
    }
    NSTextView *tv = (NSTextView *)editor;
    NSFont *font = self.searchField.font ?: [NSFont systemFontOfSize:16 weight:NSFontWeightMedium];
    /* Do not mutate text attributes while IME has marked text (五笔 etc.). */
    BOOL hasMarked = (tv.markedRange.length > 0);
    if (!hasMarked && font && ![tv.font isEqual:font]) {
        tv.font = font;
    }
    tv.alignment = NSTextAlignmentCenter;
    tv.drawsBackground = NO;
    tv.backgroundColor = [NSColor clearColor];
    if (!hasMarked) {
        tv.textColor = [NSColor whiteColor];
    }
    tv.insertionPointColor = [NSColor whiteColor];
    tv.textContainerInset = NSZeroSize;
    tv.focusRingType = NSFocusRingTypeNone;
    /* Do not force wantsLayer — layer-backed editors flash gray chrome. */
    NSScrollView *scroll = tv.enclosingScrollView;
    if (scroll) {
        scroll.drawsBackground = NO;
        scroll.backgroundColor = [NSColor clearColor];
        scroll.borderType = NSNoBorder;
        scroll.hasVerticalScroller = NO;
        scroll.hasHorizontalScroller = NO;
        NSClipView *clip = scroll.contentView;
        if ([clip isKindOfClass:[NSClipView class]]) {
            clip.drawsBackground = NO;
            clip.backgroundColor = [NSColor clearColor];
        }
    }
}

/** Keep the live editor geometry inside its control's title rect (in-place). */
- (void)clampFieldEditor:(NSTextView *)tv toField:(NSTextField *)field reason:(NSString *)reason {
    if (!tv || !field || field.hidden) {
        return;
    }
    (void)reason;
    if ([field isKindOfClass:[MLSearchField class]]) {
        [(MLSearchField *)field ml_fitFocusChromeInPlace];
        return;
    }
    if ([self.window isKindOfClass:[MLOverlayWindow class]]) {
        [(MLOverlayWindow *)self.window ml_pinFieldEditorToHostField];
    }
    NSRect titleRect = [[field cell] titleRectForBounds:field.bounds];
    if (NSIsEmptyRect(titleRect) || NSWidth(titleRect) < 4.0 || NSHeight(titleRect) < 4.0) {
        return;
    }
    /* Never reparent out of AppKit keyboard-focus clip — size clip/editor in place. */
    for (NSView *v = tv.superview; v && v != field; v = v.superview) {
        if ([NSStringFromClass(v.class) isEqualToString:@"_NSKeyboardFocusClipView"]) {
            if ([v isKindOfClass:[NSClipView class]]) {
                ((NSClipView *)v).drawsBackground = NO;
                ((NSClipView *)v).backgroundColor = [NSColor clearColor];
            }
            v.focusRingType = NSFocusRingTypeNone;
            v.frame = titleRect;
            NSView *host = tv.enclosingScrollView ?: (NSView *)tv;
            if (host.superview == v || host == v) {
                host.frame = (host == v) ? titleRect : v.bounds;
            }
            if (host != tv) {
                tv.frame = host.bounds;
            } else if (tv.superview == v) {
                tv.frame = v.bounds;
            }
            return;
        }
    }
    NSView *host = tv.enclosingScrollView ?: (NSView *)tv;
    if (host.superview == field) {
        NSRect expected = [field convertRect:titleRect toView:field];
        if (!NSEqualRects(NSIntegralRect(host.frame), NSIntegralRect(expected))) {
            host.frame = expected;
            if (host != tv) {
                tv.frame = host.bounds;
            }
        }
    }
}

/**
 * Heal intermittent AppKit chrome: orphan field editors / scroll wrappers /
 * unexpected visual-effect panels that cover the icon grid under search.
 * Safe while editing — never ends editing or reorders known chrome via addSubview:.
 */
- (void)sanitizeOverlayChrome:(NSString *)reason {
    if (!self.window) {
        return;
    }
    NSView *content = self.window.contentView;
    if (!content) {
        return;
    }

    NSText *searchEditor = [self liveSearchEditor];
    NSText *titleEditor = [self liveTitleEditor];
    if ([searchEditor isKindOfClass:[NSTextView class]]) {
        [self styleFieldEditor:searchEditor];
        [self clampFieldEditor:(NSTextView *)searchEditor toField:self.searchField reason:reason];
    }
    if ([titleEditor isKindOfClass:[NSTextView class]]) {
        [self styleFieldEditor:titleEditor];
        [self clampFieldEditor:(NSTextView *)titleEditor toField:self.folderTitleField reason:reason];
    }

    for (NSView *sub in [content.subviews copy]) {
        if ([self isKnownOverlayChromeView:sub]) {
            continue;
        }
        if ([self isLiveFieldEditorView:sub]) {
            if ([sub isKindOfClass:[NSTextView class]]) {
                [self styleFieldEditor:(NSText *)sub];
                NSTextField *owner = (sub == (id)searchEditor ||
                                      self.window.firstResponder == self.searchField)
                    ? self.searchField : self.folderTitleField;
                if (owner == self.folderTitleField && self.folderTitleField.hidden) {
                    owner = self.searchField;
                }
                [self clampFieldEditor:(NSTextView *)sub toField:owner reason:reason];
            } else if ([sub isKindOfClass:[NSScrollView class]]) {
                NSView *doc = ((NSScrollView *)sub).documentView;
                if ([doc isKindOfClass:[NSTextView class]]) {
                    [self styleFieldEditor:(NSText *)doc];
                    NSTextField *owner = self.searchField;
                    if (self.folderTitleField && !self.folderTitleField.hidden &&
                        (self.window.firstResponder == self.folderTitleField ||
                         doc == (id)titleEditor)) {
                        owner = self.folderTitleField;
                    }
                    [self clampFieldEditor:(NSTextView *)doc toField:owner reason:reason];
                }
            }
            continue;
        }

        CGFloat area = NSWidth(sub.frame) * NSHeight(sub.frame);
        BOOL looksLikeGhost = area >= kMLChromeGhostMinArea ||
                              [sub isKindOfClass:[NSVisualEffectView class]] ||
                              [sub isKindOfClass:[NSTextView class]] ||
                              [sub isKindOfClass:[NSScrollView class]] ||
                              [sub isKindOfClass:[NSClipView class]];
        if (!looksLikeGhost) {
            continue;
        }

        [self logChromeAnomaly:[NSString stringWithFormat:@"orphan/%@", reason] view:sub];
        [sub removeFromSuperview];
    }

    if ([self.window isKindOfClass:[MLOverlayWindow class]]) {
        [(MLOverlayWindow *)self.window ml_pinFieldEditorToHostField];
    }
    [self.searchField ml_fitFocusChromeInPlace];
    [self.searchField ml_purgeStaleFocusChrome];
    [self dismissCompletionChromeWindows];
}

- (void)dismissCompletionChromeWindows {
    if (!self.window) {
        return;
    }
    /* While the search field has IME marked text, never orderOut candidate /
     * floating panels — Wubi/Pinyin candidate windows often include "Candidate"
     * in the class name and killing them mid-composition (e.g. Shift→English)
     * races AppKit text layout. Prefer firstResponder over currentEditor to
     * avoid re-entering fieldEditor: during display-cycle hit testing. */
    NSResponder *fr = self.window.firstResponder;
    if ([fr isKindOfClass:[NSTextView class]] &&
        ((NSTextView *)fr).markedRange.length > 0) {
        return;
    }
    NSRect searchInWindow = [self.searchField convertRect:self.searchField.bounds toView:nil];
    NSRect searchScreen = [self.window convertRectToScreen:searchInWindow];
    for (NSWindow *w in [NSApp windows]) {
        if (w == self.window || !w.isVisible) {
            continue;
        }
        NSString *cls = NSStringFromClass(w.class);
        BOOL looksIME = [cls rangeOfString:@"IMK" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                        [cls rangeOfString:@"TSM" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                        [cls rangeOfString:@"InputContext" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                        [cls rangeOfString:@"InputMethod" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                        [cls rangeOfString:@"Candidate" options:NSCaseInsensitiveSearch].location != NSNotFound;
        if (looksIME) {
            continue;
        }
        BOOL looksCompletion =
            [cls rangeOfString:@"Completion" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"Prediction" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"WritingTools" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [cls rangeOfString:@"AutoFill" options:NSCaseInsensitiveSearch].location != NSNotFound;
        BOOL childOfOverlay = (w.parentWindow == self.window);
        /* Small rounded panel parked directly under the search field. */
        NSRect wf = w.frame;
        BOOL underSearch = NSMaxY(wf) <= NSMinY(searchScreen) + 8.0 &&
                           NSMaxY(wf) >= NSMinY(searchScreen) - 280.0 &&
                           NSIntersectsRect(NSInsetRect(searchScreen, -80, -400), wf) &&
                           NSHeight(wf) < 360.0 && NSWidth(wf) < 720.0;
        if (looksCompletion || (childOfOverlay && underSearch)) {
            NSLog(@"[MeoLaunch][ChromeAnomaly] dismissing panel class=%@ frame=%@",
                  cls, NSStringFromRect(wf));
            [w orderOut:nil];
        }
    }
}

- (void)dismissFieldEditors {
    if (!self.window) {
        return;
    }
    [self.window endEditingFor:nil];
    [self sanitizeOverlayChrome:@"dismiss"];
    if (self.searchField) {
        self.searchField.alphaValue = 1.0;
    }
    if (self.folderTitleField) {
        self.folderTitleField.alphaValue = 1.0;
    }
}

- (void)startChromeWatchdog {
    [self stopChromeWatchdog];
    __weak typeof(self) weakSelf = self;
    /* Light touch: fit search chrome; avoid aggressive orphan stripping while typing. */
    self.chromeWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:0.35
                                                                repeats:YES
                                                                  block:^(__unused NSTimer *timer) {
                                                                      __strong typeof(weakSelf) self = weakSelf;
                                                                      if (!self || !self.visible || self.animating) {
                                                                          return;
                                                                      }
                                                                      [self.searchField ml_fitFocusChromeInPlace];
                                                                      [self.searchField ml_purgeStaleFocusChrome];
                                                                      [self dismissCompletionChromeWindows];
                                                                  }];
    [[NSRunLoop mainRunLoop] addTimer:self.chromeWatchdogTimer forMode:NSRunLoopCommonModes];
}

- (void)stopChromeWatchdog {
    [self.chromeWatchdogTimer invalidate];
    self.chromeWatchdogTimer = nil;
}

- (void)cancelChromeScrub {
    self.chromeScrubGeneration += 1;
}

/** After focus: restyle+fit for a couple frames (not a long scrub storm). */
- (void)schedulePostFocusChromeScrub {
    self.chromeScrubGeneration += 1;
    NSUInteger gen = self.chromeScrubGeneration;
    __weak typeof(self) weakSelf = self;
    static const double kDelays[] = { 0.0, 0.016, 0.05 };
    for (size_t i = 0; i < sizeof(kDelays) / sizeof(kDelays[0]); i++) {
        double delay = kDelays[i];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           __strong typeof(weakSelf) self = weakSelf;
                           if (!self || self.chromeScrubGeneration != gen || !self.visible) {
                               return;
                           }
                           NSText *editor = [self.searchField currentEditor];
                           if (editor) {
                               [self styleFieldEditor:editor];
                               if ([editor isKindOfClass:[NSTextView class]]) {
                                   [self clampFieldEditor:(NSTextView *)editor
                                                  toField:self.searchField
                                                   reason:[NSString stringWithFormat:@"focus+%.0fms", delay * 1000.0]];
                               }
                           } else {
                               [self.searchField ml_fitFocusChromeInPlace];
                           }
                           [self.searchField ml_purgeStaleFocusChrome];
                           [self dismissCompletionChromeWindows];
                       });
    }
}

- (void)prewarmFieldEditor {
    if (![self.window isKindOfClass:[MLOverlayWindow class]]) {
        return;
    }
    /* Touch AppKit field editor so first focus is not a cold gray insert. */
    [(MLOverlayWindow *)self.window ml_styledFieldEditor];
}

- (void)focusSearchFieldNow {
    if (!self.visible || !self.searchField || !self.searchFocusArmed) {
        return;
    }
    self.prefersSearchFocus = YES;
    [self prewarmFieldEditor];
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyWindow];

    if ([self.searchField currentEditor] != nil) {
        [self styleFieldEditor:[self.searchField currentEditor]];
        [self clampFieldEditor:(NSTextView *)[self.searchField currentEditor]
                       toField:self.searchField
                        reason:@"refocus"];
        [self schedulePostFocusChromeScrub];
        return;
    }

    BOOL ok = [self.window makeFirstResponder:self.searchField];
    if (!ok) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.visible || !self.prefersSearchFocus || !self.searchFocusArmed) {
                return;
            }
            [self prewarmFieldEditor];
            [self.window makeKeyWindow];
            [self.window makeFirstResponder:self.searchField];
            NSText *editor = [self.searchField currentEditor];
            if (editor) {
                [self styleFieldEditor:editor];
                if ([editor isKindOfClass:[NSTextView class]]) {
                    [self clampFieldEditor:(NSTextView *)editor toField:self.searchField reason:@"focus-retry"];
                }
                [editor setSelectedRange:NSMakeRange(0, 0)];
            } else {
                [self.searchField selectText:nil];
                editor = [self.searchField currentEditor];
                if (editor && [editor isKindOfClass:[NSTextView class]]) {
                    [self styleFieldEditor:editor];
                    [self clampFieldEditor:(NSTextView *)editor toField:self.searchField reason:@"selectText-retry"];
                    [editor setSelectedRange:NSMakeRange([[editor string] length], 0)];
                }
            }
            [self.searchField ml_fitFocusChromeInPlace];
            [self schedulePostFocusChromeScrub];
        });
        return;
    }

    NSText *editor = [self.searchField currentEditor];
    if (editor) {
        [self styleFieldEditor:editor];
        if ([editor isKindOfClass:[NSTextView class]]) {
            [self clampFieldEditor:(NSTextView *)editor toField:self.searchField reason:@"focus"];
        }
        [editor setSelectedRange:NSMakeRange([[editor string] length], 0)];
    } else {
        [self.searchField selectText:nil];
        editor = [self.searchField currentEditor];
        if (editor) {
            [self styleFieldEditor:editor];
            if ([editor isKindOfClass:[NSTextView class]]) {
                [self clampFieldEditor:(NSTextView *)editor toField:self.searchField reason:@"selectText"];
            }
            [editor setSelectedRange:NSMakeRange([[editor string] length], 0)];
        }
    }
    [self.searchField ml_fitFocusChromeInPlace];
    [self schedulePostFocusChromeScrub];
    NSLog(@"[MeoLaunch] search field focused (firstResponder=%@ key=%d)",
          NSStringFromClass([self.window.firstResponder class]),
          self.window.isKeyWindow ? 1 : 0);
}

- (void)focusSearchField {
    if (!self.visible || !self.searchField) {
        return;
    }
    if (!self.searchFocusArmed) {
        return;
    }
    /* Wait until Option (hotkey) is released so Space is not delivered into the editor. */
    if ([NSEvent modifierFlags] & NSEventModifierFlagOption) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           [weakSelf focusSearchField];
                       });
        return;
    }
    [self focusSearchFieldNow];
}

- (void)overlayWindowDidBecomeKey:(NSNotification *)note {
    if (note.object != self.window || !self.visible || !self.prefersSearchFocus) {
        return;
    }
    if (!self.searchFocusArmed) {
        return;
    }
    NSText *editor = [self.searchField currentEditor];
    if (editor) {
        [self styleFieldEditor:editor];
        if ([editor isKindOfClass:[NSTextView class]]) {
            [self clampFieldEditor:(NSTextView *)editor toField:self.searchField reason:@"didBecomeKey"];
        }
        [self.searchField ml_fitFocusChromeInPlace];
        return;
    }
    [self focusSearchField];
}

- (void)releaseFilterBuffer {
    free(self.filterIndices);
    self.filterIndices = NULL;
    self.filterCapacity = 0;
    self.filterCount = 0;
    if (self.gridView) {
        self.gridView.visibleIndices = NULL;
        self.gridView.visibleCount = 0;
    }
}

- (void)scheduleDelayedIconPurge {
    self.iconPurgeGeneration += 1;
    NSUInteger gen = self.iconPurgeGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(kMLOverlayIconRAMPurgeSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || self.iconPurgeGeneration != gen) {
                           return;
                       }
                       if (self.visible || self.animating) {
                           return;
                       }
                       /* RAM only — disk thumbnails stay for fast cold reopen. */
                       [self.iconCache purge];
                       MLLogMemory(@"delayed-purge", self.iconCache.cachedCount);
                       NSLog(@"[MeoLaunch] Overlay icon RAM purged (%.0fs idle; disk kept)",
                             kMLOverlayIconRAMPurgeSeconds);
                   });
}

- (void)cancelDelayedIconPurge {
    self.iconPurgeGeneration += 1;
}

- (void)show {
    [self showWithFade:YES];
}

- (void)showImmediate {
    [self showCritical];
    __weak typeof(self) weakSelf = self;
    NSUInteger gen = self.showGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.showGeneration != gen || !self.visible) {
            return;
        }
        [self showDeferredChrome];
    });
}

- (void)showCritical {
    [MLGhostPanelProbe install];
    self.animating = NO;
    self.showGeneration += 1;
    [self cancelDelayedIconPurge];

    BOOL warmReuse = (self.window != nil);
    [self ensureWindow];
    [self ensureBlurViewAttached];
    if (warmReuse) {
        NSLog(@"[MeoLaunch] Overlay warm-reuse");
    }
    self.lastParkedAt = nil;

    self.searchField.refusesFirstResponder = YES;
    [self.gridView cancelActiveDrag];
    [self dismissFieldEditors];
    [self.searchField ml_purgeStaleFocusChrome];

    NSScreen *screen = [self preferredScreen];
    if (screen) {
        [self.window setFrame:screen.frame display:NO];
    }

    self.gridView.gridConfig = self.config.gridConfig;
    self.gridView.wheelThreshold = self.config.wheelThreshold > 0 ? self.config.wheelThreshold : 8.0;
    self.searchField.stringValue = @"";
    self.openFolderId = nil;
    self.focusFolderTitleOnEnter = NO;
    self.folderTitleField.hidden = YES;
    self.prefersSearchFocus = YES;
    self.searchFocusArmed = NO;

    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (front && ![front.bundleIdentifier isEqualToString:[[NSBundle mainBundle] bundleIdentifier]]) {
        self.previousApp = front;
    }

    self.visible = YES;

    if ([self.delegate respondsToSelector:@selector(overlayControllerWillShow:)]) {
        [self.delegate overlayControllerWillShow:self];
    }

    [self applyBackdropAppearance];
    /* Fast path: avoid full layoutChrome sanitize before first pixel. */
    if (self.blurView) {
        self.blurView.frame = self.window.contentView.bounds;
    }
    if (self.tintView) {
        self.tintView.frame = self.window.contentView.bounds;
    }

    self.window.alphaValue = 1.0;
    /* Do not makeKeyAndOrderFront — that runs `_selectFirstKeyView` and injects
     * `_NSKeyboardFocusClipView` before layout (zero-size ghost + Option+Space crash). */
    self.searchField.refusesFirstResponder = YES;
    [NSApp activateIgnoringOtherApps:YES];
    [self.window orderFrontRegardless];
    if (self.gridView) {
        [self.window makeFirstResponder:self.gridView];
    }
    [self.window makeKeyWindow];
    /* Cheap: Esc / outside-click must work even if deferred chrome is one turn late. */
    [self installEscapeMonitor];
    [self installOutsideClickMonitors];

    /*
     * S2: After first pixel — size grid + kick page-0 (+neighbor) Slim loads
     * this turn. Do not defer icon prefetch to showDeferredChrome.
     */
    [self resetChromeAlpha];
    if (self.gridView) {
        [self layoutChrome];
        [self applyFilterWithQuery:@""];
    }

    MLLogMemory(@"show-critical", self.iconCache.cachedCount);
    [MLGhostPanelProbe attachOverlayWindow:self.window searchField:self.searchField];
    [MLGhostPanelProbe noteEvent:warmReuse ? @"showCritical-warm" : @"showCritical-cold"];
    [MLGhostPanelProbe dumpSnapshot:warmReuse ? @"showCritical-warm" : @"showCritical-cold"];
}

- (void)showDeferredChrome {
    if (!self.visible || !self.window) {
        return;
    }
    NSUInteger gen = self.showGeneration;

    [MLGhostPanelProbe noteEvent:@"showDeferred-begin"];
    [self applyBackdropAppearance];
    [self layoutChrome];
    [self applyFilterWithQuery:@""];

    self.searchFocusArmed = YES;
    self.searchField.refusesFirstResponder = NO;
    [self.searchField ml_purgeStaleFocusChrome];
    [self focusSearchField];
    [self startChromeWatchdog];
    [self.searchField ml_fitFocusChromeInPlace];
    [self dismissCompletionChromeWindows];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || self.showGeneration != gen || !self.visible) {
                           return;
                       }
                       if ([self.searchField currentEditor] == nil) {
                           [self focusSearchField];
                       } else {
                           [self.searchField ml_fitFocusChromeInPlace];
                       }
                   });

    NSScreen *screen = [self preferredScreen];
    MLLogMemory(@"show", self.iconCache.cachedCount);
    NSLog(@"[MeoLaunch] Overlay shown on %@ (%zu apps, pages=%ld, search=%@)",
          screen.localizedName ?: @"screen",
          self.appIndex ? self.appIndex->count : 0,
          (long)[self.gridView pageCount],
          NSStringFromRect(self.searchField.frame));
    [MLGhostPanelProbe dumpSnapshot:@"showDeferred-end"];
    [MLGhostPanelProbe scheduleShowBurst];
}

- (void)showWithFade:(BOOL)fade {
    if (!fade) {
        [self showImmediate];
        return;
    }

    [self showCritical];
    NSUInteger gen = self.showGeneration;
    NSTimeInterval dur = [self fadeDuration];
    if (dur > 0) {
        self.window.alphaValue = 0.01;
        self.animating = YES;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = dur;
            ctx.allowsImplicitAnimation = YES;
            self.window.animator.alphaValue = 1.0;
        } completionHandler:^{
            if (self.showGeneration != gen) {
                return;
            }
            self.window.alphaValue = 1.0;
            self.animating = NO;
        }];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((dur + 0.25) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           __strong typeof(weakSelf) self = weakSelf;
                           if (!self || self.showGeneration != gen) {
                               return;
                           }
                           self.window.alphaValue = 1.0;
                           self.animating = NO;
                       });
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.showGeneration != gen || !self.visible) {
            return;
        }
        [self showDeferredChrome];
    });
}

- (void)finishHide {
    self.chromeScrubGeneration += 1;
    [self.searchDebounceTimer invalidate];
    self.searchDebounceTimer = nil;
    [self stopChromeWatchdog];
    [self.gridView cancelActiveDrag];
    [self dismissFieldEditors];
    self.searchField.refusesFirstResponder = YES;
    /* Purge after AppKit finishes resigning first responder — removing a live
     * `_NSKeyboardFocusClipView` crashes in its dealloc (hotkey Option+Space). */
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        [self.searchField ml_purgeStaleFocusChrome];
    });
    if (self.openFolderId.length > 0) {
        [self commitFolderTitleIfNeeded];
        self.openFolderId = nil;
        /* folderTitleField may already be gone on re-entrant hide */
        self.folderTitleField.hidden = YES;
    }

    /* Stop any in-flight window alpha animation before parking warm. */
    NSWindow *w = self.window;
    if (w) {
        [w.animator setAlphaValue:w.alphaValue];
        w.alphaValue = 1.0;
        [w orderOut:nil];
        [w makeFirstResponder:nil];
        [w endEditingFor:nil];
    }

    /* Drop VisualEffect while parked — keep NSWindow + light chrome for warm-reuse. */
    [self stripWarmBlurView];

    self.visible = NO;
    self.animating = NO;
    self.prefersSearchFocus = NO;
    self.searchFocusArmed = NO;
    self.lastParkedAt = [NSDate date];

    NSRunningApplication *prev = self.previousApp;
    self.previousApp = nil;
    if (prev && !prev.isTerminated) {
        [prev activateWithOptions:(NSApplicationActivationOptions)0];
    }
    if ([self.delegate respondsToSelector:@selector(overlayControllerDidHide:)]) {
        [self.delegate overlayControllerDidHide:self];
    }

    /* Keep window warm for fast re-show; purge heavy caches on a delay. */
    [self releaseFilterBuffer];
    if (self.gridView) {
        [self.gridView clearFolderCompositeCache];
    }
    [self scheduleDelayedIconPurge];
    MLLogMemory(@"hide-warm", self.iconCache.cachedCount);
    NSLog(@"[MeoLaunch] Overlay hidden (warm park)");
    [MLGhostPanelProbe noteEvent:@"hide-warm"];
}

- (void)hide {
    if (!self.visible && !self.window.isVisible) {
        return;
    }
    [self removeEscapeMonitor];
    [self removeOutsideClickMonitors];
    self.showGeneration += 1;
    NSUInteger gen = self.showGeneration;

    NSTimeInterval dur = [self fadeDuration];
    if (dur <= 0 || !self.window) {
        [self finishHide];
        return;
    }

    self.animating = YES;
    NSWindow *w = self.window;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = dur;
        ctx.allowsImplicitAnimation = YES;
        w.animator.alphaValue = 0.0;
    } completionHandler:^{
        if (self.showGeneration != gen) {
            return;
        }
        [self finishHide];
    }];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((dur + 0.25) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || self.showGeneration != gen) {
                           return;
                       }
                       if (self.visible || self.animating) {
                           [self finishHide];
                       }
                   });
}

/** Skip fade — park warm immediately (Reveal in Finder / other handoff cases). */
- (void)hideImmediate {
    if (!self.visible && !self.window.isVisible) {
        return;
    }
    [self removeEscapeMonitor];
    [self removeOutsideClickMonitors];
    self.showGeneration += 1;
    /* Cancel in-flight fade so completion cannot re-enter finishHide late. */
    NSWindow *w = self.window;
    if (w) {
        [w.animator setAlphaValue:w.alphaValue];
        w.alphaValue = 0.0;
        [w orderOut:nil];
    }
    [self finishHide];
}

- (BOOL)isVisible {
    return self.visible;
}

- (NSString *)overlayResidenceState {
    if (self.visible) {
        return @"visible";
    }
    if (self.window) {
        return @"warm";
    }
    return @"cold";
}

- (BOOL)isOverlayWindowWarm {
    return !self.visible && self.window != nil;
}

- (void)reclaimIdleCachesIfHiddenUnderPressure:(BOOL)underPressure {
    if (self.visible || self.animating) {
        return;
    }
    [self releaseFilterBuffer];
    if (self.gridView) {
        [self.gridView clearFolderCompositeCache];
    }
    if (!underPressure) {
        return;
    }
    [self cancelDelayedIconPurge];
    [self.iconCache purge];
    MLLogMemory(@"pressure-icon-purge", self.iconCache.cachedCount);
}

- (void)destroyWarmOverlayIfNeededForce:(BOOL)force {
    if (self.visible || self.animating) {
        return;
    }
    if (!self.window) {
        return;
    }
    if (!force) {
        if (!self.lastParkedAt) {
            return;
        }
        NSTimeInterval parked = [[NSDate date] timeIntervalSinceDate:self.lastParkedAt];
        if (parked < kMLOverlayWarmIdleDestroySeconds) {
            return;
        }
    }
    NSLog(@"[MeoLaunch] Overlay cold-destroy (force=%d)", force ? 1 : 0);
    [self destroyOverlayWindow];
    self.lastParkedAt = nil;
    MLLogMemory(@"hide-destroyed", self.iconCache.cachedCount);
}

- (void)refreshIconCachesFromApps {
    [self cancelDelayedIconPurge];
    [self.iconCache purgeAllCaches];
    if (self.gridView) {
        [self.gridView clearFolderCompositeCache];
        [self.gridView reloadData];
    }
    NSLog(@"[MeoLaunch] Overlay icon caches refreshed (RAM+disk)");
}

- (void)setIconCacheMaxEntries:(NSUInteger)maxEntries {
    if (maxEntries < 32) {
        maxEntries = 32;
    }
    if (maxEntries > 256) {
        maxEntries = 256;
    }
    self.iconCache.maxEntries = maxEntries;
    /* Cap dropped a lot → free memory now; else next insert evicts via LRU. */
    if (self.iconCache.cachedCount > maxEntries) {
        [self.iconCache purge];
    }
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidBeginEditing:(NSNotification *)obj {
    NSControl *control = obj.object;
    if (control != self.searchField && control != self.folderTitleField) {
        return;
    }
    if ([control isKindOfClass:[MLSearchField class]]) {
        [(MLSearchField *)control ml_fitFocusChromeInPlace];
    }
    NSText *editor = [control currentEditor];
    [self styleFieldEditor:editor];
    if ([editor isKindOfClass:[NSTextView class]] && [control isKindOfClass:[NSTextField class]]) {
        [self clampFieldEditor:(NSTextView *)editor toField:(NSTextField *)control reason:@"beginEdit"];
    }
    [self.searchField ml_purgeStaleFocusChrome];
    [self schedulePostFocusChromeScrub];
}

- (void)controlTextDidChange:(NSNotification *)obj {
    if (obj.object == self.folderTitleField) {
        return;
    }
    NSString *query = self.searchField.stringValue ?: @"";
    /* Immediate filter so the first keystroke updates the grid. */
    [self applyFilterWithQuery:query];

    [self.searchDebounceTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.searchDebounceTimer = [NSTimer scheduledTimerWithTimeInterval:0.02
                                                                repeats:NO
                                                                  block:^(__unused NSTimer *timer) {
                                                                      __strong typeof(weakSelf) self = weakSelf;
                                                                      if (!self) {
                                                                          return;
                                                                      }
                                                                      self.searchDebounceTimer = nil;
                                                                      [self applyFilterWithQuery:self.searchField.stringValue ?: @""];
                                                                  }];
    [[NSRunLoop mainRunLoop] addTimer:self.searchDebounceTimer forMode:NSRunLoopCommonModes];
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    if (obj.object == self.folderTitleField) {
        [self commitFolderTitleIfNeeded];
    }
}

- (BOOL)control:(NSControl *)control
       textView:(NSTextView *)textView
doCommandBySelector:(SEL)commandSelector {
    (void)textView;
    /* Never [textView doCommandBySelector:] here — NSTextView asks this
     * delegate again and recurses until stack overflow (e.g. Right Arrow).
     * Return NO so the field editor applies the command itself. */

    /* Borderless overlay has no safe key-view loop; swallow Tab. */
    if (commandSelector == @selector(insertTab:) ||
        commandSelector == @selector(insertBacktab:)) {
        return YES;
    }

    if (control == self.folderTitleField) {
        if (commandSelector == @selector(insertNewline:) ||
            commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
            [self commitFolderTitleIfNeeded];
            self.prefersSearchFocus = NO;
            [self.window makeFirstResponder:self.gridView];
            return YES;
        }
        if (commandSelector == @selector(cancelOperation:)) {
            [self exitFolderSavingTitle:YES];
            return YES;
        }
        return NO;
    }
    if (commandSelector == @selector(insertNewline:) ||
        commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        [self focusGridSelectingFirst];
        return YES;
    }
    if (commandSelector == @selector(moveDown:)) {
        [self focusGridSelectingFirst];
        return YES;
    }
    return NO;
}

#pragma mark - MLSearchFieldSettingsDelegate

- (void)searchFieldDidClickSettings:(MLSearchField *)field {
    (void)field;
    if ([self.delegate respondsToSelector:@selector(overlayControllerDidRequestPreferences:)]) {
        [self.delegate overlayControllerDidRequestPreferences:self];
    }
}

#pragma mark - MLGridViewDelegate

- (NSInteger)visibleIndexForPath:(NSString *)path {
    if (!path.length || !self.appIndex) {
        return -1;
    }
    size_t total = [self.gridView visibleItemCount];
    const uint32_t *indices = self.gridView.visibleIndices;
    for (size_t i = 0; i < total; i++) {
        uint32_t appIdx = indices ? indices[i] : (uint32_t)i;
        if (appIdx >= self.appIndex->count) {
            continue;
        }
        const char *cpath = self.appIndex->items[appIdx].path;
        if (!cpath) {
            continue;
        }
        if ([path isEqualToString:[NSString stringWithUTF8String:cpath]]) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (void)resetChromeAlpha {
    if (!self.window) {
        return;
    }
    self.gridView.alphaValue = 1.0;
    self.blurView.alphaValue = 1.0;
    self.tintView.alphaValue = 1.0;
    self.searchField.alphaValue = 1.0;
    self.recentStrip.alphaValue = 1.0;
    self.pageIndicator.alphaValue = 1.0;
    self.dismissBackground.alphaValue = 1.0;
}

- (BOOL)shouldShowRecentStrip {
    if (!self.config.overlayRecentAppsEnabled || !self.recentAppsStore || !self.recentStrip) {
        return NO;
    }
    if (self.openFolderId.length > 0) {
        return NO;
    }
    NSString *query = self.searchField.stringValue ?: @"";
    if (![self queryIsEmpty:query]) {
        return NO;
    }
    return self.recentAppsStore.paths.count > 0;
}

- (NSUInteger)recentAppsCapacity {
    CGFloat width = 0;
    if (self.recentStrip && NSWidth(self.recentStrip.bounds) > 1.0) {
        width = NSWidth(self.recentStrip.bounds);
    } else if (self.window) {
        width = NSWidth(self.window.contentView.bounds);
    } else {
        NSScreen *screen = [self preferredScreen];
        width = screen ? NSWidth(screen.frame) : 1280.0;
    }
    return [MLRecentAppsStripView maxCountForWidth:width];
}

- (void)refreshRecentStrip {
    if (!self.recentStrip) {
        [self layoutChrome];
        return;
    }
    /* Prune only when becoming visible — avoid disk hits on every filter keystroke. */
    if (self.visible) {
        [self.recentAppsStore pruneMissingApps];
    }
    /* First layout so capacity matches the live strip width. */
    [self layoutChrome];
    NSUInteger maxCount = [self recentAppsCapacity];
    [self.recentAppsStore trimToMaxCount:maxCount];
    NSArray<NSString *> *all = self.recentAppsStore.paths ?: @[];
    if (all.count > maxCount) {
        all = [all subarrayWithRange:NSMakeRange(0, maxCount)];
    }
    self.recentStrip.paths = all;
    /* Kick Slim loads in parallel with grid page-0 (no sync rasterize in drawRect). */
    for (NSString *path in all) {
        if (path.length == 0 || [self.iconCache cachedIconForPath:path]) {
            continue;
        }
        __weak typeof(self) weakSelf = self;
        [self.iconCache loadIconForPath:path onLoaded:^(__unused NSString *p, __unused NSImage *img) {
            [weakSelf.recentStrip setNeedsDisplay:YES];
        }];
    }
    [self.recentStrip reloadData];
    [self layoutChrome];
}

- (void)recordRecentLaunchIfEnabled:(NSString *)path {
    if (!self.config.overlayRecentAppsEnabled || !self.recentAppsStore || path.length == 0) {
        return;
    }
    [self.recentAppsStore recordPath:path maxCount:[self recentAppsCapacity]];
}

- (void)fillIconMenuFlags:(MLOverlayIconMenuFlags *)flags forAppPath:(NSString *)path {
    if (!flags) {
        return;
    }
    if (path.length == 0) {
        flags.isApp = NO;
        flags.canPin = NO;
        flags.folderIds = @[];
        flags.folderNames = @[];
        return;
    }
    flags.isApp = YES;
    flags.appPath = path.stringByStandardizingPath;
    flags.canPin = (flags.appPath.length > 0);
    flags.pinned = (self.pinStore != nil && [self.pinStore isPinned:flags.appPath]);
    flags.canUninstall = [MLAppUninstaller canAttemptUninstallAtPath:flags.appPath];

    NSString *currentFolder = [self.layoutStore folderIdContainingAppPath:flags.appPath];
    if (!currentFolder.length && self.openFolderId.length) {
        currentFolder = self.openFolderId;
    }
    NSArray<NSDictionary *> *infos = [self.layoutStore rootFolderInfos];
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSDictionary *info in infos) {
        NSString *fid = info[@"id"];
        if (fid.length == 0) {
            continue;
        }
        if (currentFolder.length && [fid isEqualToString:currentFolder]) {
            continue;
        }
        NSString *name = info[@"name"];
        [ids addObject:fid];
        [names addObject:name ?: @""];
    }
    flags.folderIds = ids;
    flags.folderNames = names;
}

- (void)handleIconMenuAction:(MLOverlayIconMenuAction)action
                     forPath:(NSString *)path
                    folderId:(NSString *)folderId {
    if (path.length == 0) {
        return;
    }
    path = path.stringByStandardizingPath;
    switch (action) {
        case MLOverlayIconMenuActionOpen: {
            NSInteger recentIdx = [self.recentStrip.paths indexOfObject:path];
            if (recentIdx == NSNotFound) {
                recentIdx = [self.recentStrip.paths indexOfObject:path.stringByStandardizingPath];
            }
            if (recentIdx != NSNotFound && self.recentStrip && !self.recentStrip.hidden) {
                NSRect iconRect = [self.recentStrip iconRectAtIndex:recentIdx];
                NSImage *icon = [self.recentStrip iconImageAtIndex:recentIdx];
                [self activateAppAtPath:path
                              iconImage:icon
                         iconRectInView:iconRect
                               fromView:self.recentStrip];
            } else {
                [self activateAppAtPath:path
                              iconImage:nil
                         iconRectInView:NSZeroRect
                               fromView:nil];
            }
            break;
        }
        case MLOverlayIconMenuActionRevealInFinder:
            self.previousApp = nil;
            [self hideImmediate];
            [self revealAppInFinderAtPath:path];
            break;
        case MLOverlayIconMenuActionPinToggle:
            if (!self.pinStore || path.length == 0) {
                break;
            }
            if ([self.pinStore isPinned:path]) {
                [self.pinStore unpinPath:path];
            } else {
                [self.pinStore pinPath:path];
            }
            break;
        case MLOverlayIconMenuActionMoveToFolder: {
            if (folderId.length == 0) {
                break;
            }
            NSString *wasOpen = [self.openFolderId copy];
            if (![self.layoutStore moveAppAtPath:path intoFolderId:folderId]) {
                break;
            }
            if (wasOpen.length && !ml_layout_folder_by_id(self.layoutStore.layout, wasOpen.UTF8String)) {
                [self exitFolderSavingTitle:NO];
            } else {
                NSString *q = self.searchField.stringValue ?: @"";
                [self applyFilterWithQuery:q preservePage:YES];
            }
            break;
        }
        case MLOverlayIconMenuActionUninstall:
            [self presentUninstallForAppAtPath:path];
            break;
    }
}

- (void)activateAppAtPath:(NSString *)path
                iconImage:(NSImage *)icon
           iconRectInView:(NSRect)iconRect
                 fromView:(NSView *)sourceView {
    if (path.length == 0 || self.animating) {
        return;
    }
    NSLog(@"[MeoLaunch] launch %@", path);
    self.previousApp = nil;
    [self recordRecentLaunchIfEnabled:path];

    if (!icon && path.length) {
        CGFloat pts = NSIsEmptyRect(iconRect) ? self.iconCache.iconPointSize
                                              : NSWidth(iconRect);
        if (pts < 8.0) {
            pts = 64.0;
        }
        icon = [self.iconCache slimIconForPath:path pointSize:pts];
    }

    if (NSIsEmptyRect(iconRect) || !icon || !sourceView) {
        [self removeEscapeMonitor];
        self.showGeneration += 1;
        [self finishHide];
        [self openApplicationAtPath:path];
        return;
    }

    NSView *content = self.window.contentView;
    NSView *layerHost = self.animationHost ?: content;
    NSRect startRect = [sourceView convertRect:iconRect toView:layerHost];
    if (NSWidth(startRect) < 8.0 || NSHeight(startRect) < 8.0) {
        [self removeEscapeMonitor];
        self.showGeneration += 1;
        [self finishHide];
        [self openApplicationAtPath:path];
        return;
    }

    layerHost.wantsLayer = YES;
    CGFloat w = NSWidth(startRect);
    CGFloat h = NSHeight(startRect);
    CGFloat midX = NSMidX(startRect);
    CGFloat midY = NSMidY(startRect);

    NSImage *raster = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [raster lockFocus];
    [icon drawInRect:NSMakeRect(0, 0, w, h)
            fromRect:NSZeroRect
           operation:NSCompositingOperationSourceOver
            fraction:1.0
      respectFlipped:YES
               hints:nil];
    [raster unlockFocus];

    NSRect proposed = NSMakeRect(0, 0, w, h);
    CGImageRef cgImage = [raster CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!cgImage) {
        [self removeEscapeMonitor];
        self.showGeneration += 1;
        [self finishHide];
        [self openApplicationAtPath:path];
        return;
    }

    CALayer *iconLayer = [CALayer layer];
    iconLayer.contents = (__bridge id)cgImage;
    iconLayer.contentsGravity = kCAGravityResize;
    iconLayer.contentsScale = self.window.backingScaleFactor;
    iconLayer.bounds = CGRectMake(0, 0, w, h);
    iconLayer.anchorPoint = CGPointMake(0.5, 0.5);
    iconLayer.position = CGPointMake(midX, midY);
    iconLayer.opacity = 1.0;
    [layerHost.layer addSublayer:iconLayer];

    [self removeEscapeMonitor];
    self.showGeneration += 1;
    self.animating = YES;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.26;
        ctx.allowsImplicitAnimation = YES;
        self.gridView.animator.alphaValue = 0.0;
        self.blurView.animator.alphaValue = 0.0;
        self.tintView.animator.alphaValue = 0.0;
        self.searchField.animator.alphaValue = 0.0;
        self.recentStrip.animator.alphaValue = 0.0;
        self.pageIndicator.animator.alphaValue = 0.0;
        self.dismissBackground.animator.alphaValue = 0.0;
    } completionHandler:nil];

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform"];
    scale.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    scale.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(1.65, 1.65, 1.0)];

    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @1.0;
    fade.toValue = @0.0;

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[ scale, fade ];
    group.duration = 0.28;
    group.fillMode = kCAFillModeForwards;
    group.removedOnCompletion = NO;
    group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];

    __weak typeof(self) weakSelf = self;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        [iconLayer removeFromSuperlayer];
        [self resetChromeAlpha];
        [self finishHide];
        [self openApplicationAtPath:path];
    }];
    [iconLayer addAnimation:group forKey:@"ml.launch"];
    [CATransaction commit];
}

- (void)gridView:(MLGridView *)gridView didActivateAppAtPath:(NSString *)path {
    (void)gridView;
    if (path.length == 0 || self.animating) {
        return;
    }

    NSInteger vis = self.gridView.selectedVisibleIndex;
    if (vis < 0) {
        vis = [self visibleIndexForPath:path];
        if (vis >= 0) {
            self.gridView.selectedVisibleIndex = vis;
        }
    }

    NSRect iconRect = [self.gridView iconRectForVisibleIndex:vis];
    NSImage *icon = [self.gridView iconImageForVisibleIndex:vis];
    [self activateAppAtPath:path iconImage:icon iconRectInView:iconRect fromView:self.gridView];
}

- (void)recentAppsStrip:(MLRecentAppsStripView *)strip didActivatePath:(NSString *)path {
    (void)strip;
    if (path.length == 0 || self.animating) {
        return;
    }
    NSInteger idx = [self.recentStrip.paths indexOfObject:path];
    if (idx == NSNotFound) {
        idx = [self.recentStrip.paths indexOfObject:path.stringByStandardizingPath];
    }
    NSRect iconRect = [self.recentStrip iconRectAtIndex:idx];
    NSImage *icon = [self.recentStrip iconImageAtIndex:idx];
    [self activateAppAtPath:path iconImage:icon iconRectInView:iconRect fromView:self.recentStrip];
}

- (void)recentAppsStripDidClickBackground:(MLRecentAppsStripView *)strip {
    (void)strip;
    if (self.openFolderId.length > 0) {
        [self exitFolderSavingTitle:YES];
        return;
    }
    [self hide];
}

- (void)recentAppsStrip:(MLRecentAppsStripView *)strip
         iconMenuFlags:(MLOverlayIconMenuFlags *)flags
               forPath:(NSString *)path {
    (void)strip;
    [self fillIconMenuFlags:flags forAppPath:path];
}

- (void)recentAppsStrip:(MLRecentAppsStripView *)strip
 didSelectIconMenuAction:(MLOverlayIconMenuAction)action
                forPath:(NSString *)path
               folderId:(NSString *)folderId {
    (void)strip;
    [self handleIconMenuAction:action forPath:path folderId:folderId];
}

- (void)openApplicationAtPath:(NSString *)path {
    [MLAppLauncher openApplicationAtPath:path];
}

- (void)gridViewDidClickBackground:(MLGridView *)gridView {
    (void)gridView;
    if (self.openFolderId.length > 0) {
        [self exitFolderSavingTitle:YES];
        return;
    }
    [self hide];
}

- (void)gridView:(MLGridView *)gridView
    iconMenuFlags:(MLOverlayIconMenuFlags *)flags
 forVisibleIndex:(NSInteger)vis {
    if (!flags) {
        return;
    }
    NSString *path = flags.appPath.length ? flags.appPath : [gridView appPathAtVisibleIndex:vis];
    if (path.length == 0 || [gridView isFolderAtVisibleIndex:vis]) {
        flags.isApp = NO;
        flags.canPin = NO;
        flags.folderIds = @[];
        flags.folderNames = @[];
        return;
    }
    [self fillIconMenuFlags:flags forAppPath:path];
}

- (void)gridView:(MLGridView *)gridView
    didSelectIconMenuAction:(MLOverlayIconMenuAction)action
            atVisibleIndex:(NSInteger)vis
                  folderId:(NSString *)folderId {
    NSString *path = [gridView appPathAtVisibleIndex:vis];
    if (path.length == 0) {
        return;
    }
    if (action == MLOverlayIconMenuActionOpen) {
        gridView.selectedVisibleIndex = vis;
        [self gridView:gridView didActivateAppAtPath:path];
        return;
    }
    [self handleIconMenuAction:action forPath:path folderId:folderId];
}

/**
 * Reveal the .app in the default file viewer (MeoFind when set as folder default):
 * open the *parent* directory and select the package — never browse into Contents.
 *
 * Do not `tell application "Finder"`: that opens Finder *and* forwards reveal to
 * MeoFind. Prefer `open -R` (kAERevealSelection) so only the default viewer runs.
 * MeoFind must treat .app as a selectable package (see ExternalFolderOpenRequestResolver).
 */
- (void)revealAppInFinderAtPath:(NSString *)path {
    if (path.length == 0) {
        return;
    }
    NSString *reveal = path.stringByStandardizingPath.length ? path.stringByStandardizingPath : path;
    while (reveal.length > 1 && [reveal hasSuffix:@"/"]) {
        reveal = [reveal substringToIndex:reveal.length - 1];
    }
    if (reveal.length == 0) {
        return;
    }

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
    task.arguments = @[@"-R", reveal];
    NSError *launchErr = nil;
    if (![task launchAndReturnError:&launchErr]) {
        NSLog(@"[MeoLaunch] open -R failed: %@ — fallback selectFile", launchErr);
        NSString *parent = reveal.stringByDeletingLastPathComponent;
        [[NSWorkspace sharedWorkspace] selectFile:reveal inFileViewerRootedAtPath:parent ?: @""];
    }

    /* Cold-start MeoFind may appear behind MeoLaunch; nudge it front after launch. */
    [self activateDefaultFileViewerAfterReveal];
}

/** Best-effort: bring MeoFind (default file viewer) to front after open -R. */
- (void)activateDefaultFileViewerAfterReveal {
    static NSString *const kMeoFindBundleID = @"com.explorer.app";
    static const double kDelays[] = { 0.15, 0.4, 0.9, 1.6 };
    for (size_t i = 0; i < sizeof(kDelays) / sizeof(kDelays[0]); i++) {
        double delay = kDelays[i];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           NSArray<NSRunningApplication *> *apps =
                               [NSRunningApplication runningApplicationsWithBundleIdentifier:kMeoFindBundleID];
                           NSRunningApplication *viewer = apps.firstObject;
                           if (!viewer || viewer.isTerminated) {
                               return;
                           }
                           [viewer activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                       });
    }
}

- (void)presentUninstallForAppAtPath:(NSString *)path {
    if (![MLAppUninstaller canAttemptUninstallAtPath:path]) {
        NSAlert *blocked = [[NSAlert alloc] init];
        blocked.alertStyle = NSAlertStyleInformational;
        blocked.messageText = [MLStrings t:@"overlay.uninstall.protected"];
        [blocked addButtonWithTitle:[MLStrings t:@"overlay.uninstall.ok"]];
        [self runModalAlertAboveOverlay:blocked];
        return;
    }

    NSString *pathCopy = [path.stringByStandardizingPath copy];
    NSString *name = [MLAppUninstaller displayNameAtPath:pathCopy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *uninstaller = [MLAppUninstaller findUninstallerNearAppAtPath:pathCopy];
        NSArray<NSString *> *leftovers = [MLAppUninstaller discoverLeftoversAtPath:pathCopy];
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf continueUninstallForAppAtPath:pathCopy
                                       displayName:name
                                       uninstaller:uninstaller
                                         leftovers:leftovers ?: @[]];
        });
    });
}

/**
 * Overlay uses NSStatusWindowLevel (~25). NSAlert runModal uses
 * NSModalPanelWindowLevel (~8), so a stock alert appears behind the overlay.
 * Do NOT fight that by reordering the alert on a timer (it leaves a zombie
 * window after runModal returns — buttons dead, dialog stuck).
 * Instead, temporarily drop the overlay under the modal panel, then restore.
 */
- (NSModalResponse)runModalAlertAboveOverlay:(NSAlert *)alert {
    if (!alert) {
        return NSAlertSecondButtonReturn;
    }
    [NSApp activateIgnoringOtherApps:YES];

    NSWindow *host = self.window;
    NSInteger savedLevel = host ? host.level : (NSInteger)NSStatusWindowLevel;
    BOOL savedIgnoreMouse = host ? host.ignoresMouseEvents : NO;
    if (host) {
        /* Below NSModalPanelWindowLevel so the alert is on top and receives clicks. */
        host.level = NSFloatingWindowLevel;
        host.ignoresMouseEvents = YES;
    }

    NSModalResponse response = [alert runModal];

    /* Ensure the alert panel is gone (avoids stuck chrome after modal ends). */
    NSWindow *alertWindow = alert.window;
    if (alertWindow) {
        [alertWindow orderOut:nil];
    }

    if (host) {
        host.level = savedLevel;
        host.ignoresMouseEvents = savedIgnoreMouse;
        if (self.visible) {
            [host makeKeyAndOrderFront:nil];
        }
    }
    return response;
}

- (void)continueUninstallForAppAtPath:(NSString *)path
                          displayName:(NSString *)name
                          uninstaller:(NSString *)uninstaller
                            leftovers:(NSArray<NSString *> *)leftovers {
    if (uninstaller.length) {
        NSAlert *hint = [[NSAlert alloc] init];
        hint.alertStyle = NSAlertStyleInformational;
        hint.messageText = [NSString stringWithFormat:[MLStrings t:@"overlay.uninstall.uninstaller_title"], name];
        hint.informativeText = [MLStrings t:@"overlay.uninstall.uninstaller_body"];
        [hint addButtonWithTitle:[MLStrings t:@"overlay.uninstall.open_uninstaller"]];
        [hint addButtonWithTitle:[MLStrings t:@"overlay.uninstall.trash_anyway"]];
        [hint addButtonWithTitle:[MLStrings t:@"overlay.uninstall.cancel"]];
        NSModalResponse r = [self runModalAlertAboveOverlay:hint];
        if (r == NSAlertFirstButtonReturn) {
            [MLAppLauncher openApplicationAtPath:uninstaller];
            return;
        }
        if (r != NSAlertSecondButtonReturn) {
            return;
        }
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:[MLStrings t:@"overlay.uninstall.title"], name];
    NSMutableString *body = [NSMutableString stringWithString:[MLStrings t:@"overlay.uninstall.body"]];
    if ([MLAppUninstaller isAppRunningAtPath:path]) {
        [body appendString:@"\n\n"];
        [body appendString:[MLStrings t:@"overlay.uninstall.running_note"]];
    }
    if (leftovers.count > 0) {
        [body appendString:@"\n\n"];
        [body appendFormat:[MLStrings t:@"overlay.uninstall.leftovers_body"], (unsigned long)leftovers.count];
    }
    alert.informativeText = body;

    MLUninstallLeftoverAccessory *picker = nil;
    if (leftovers.count > 0) {
        picker = [[MLUninstallLeftoverAccessory alloc] initWithPaths:leftovers
                                                      selectAllTitle:[MLStrings t:@"overlay.uninstall.select_all"]];
        alert.accessoryView = picker;
    }

    [alert addButtonWithTitle:[MLStrings t:@"overlay.uninstall.confirm"]];
    [alert addButtonWithTitle:[MLStrings t:@"overlay.uninstall.cancel"]];
    if ([self runModalAlertAboveOverlay:alert] != NSAlertFirstButtonReturn) {
        return;
    }

    NSArray<NSString *> *selectedLeftovers = picker ? [picker selectedPaths] : @[];

    NSError *error = nil;
    if (![MLAppUninstaller moveAppToTrashAtPath:path error:&error]) {
        NSAlert *fail = [[NSAlert alloc] init];
        fail.alertStyle = NSAlertStyleWarning;
        fail.messageText = [MLStrings t:@"overlay.uninstall.failed"];
        fail.informativeText = error.localizedDescription ?: @"";
        [fail addButtonWithTitle:[MLStrings t:@"overlay.uninstall.ok"]];
        [self runModalAlertAboveOverlay:fail];
        return;
    }

    if (selectedLeftovers.count > 0) {
        [MLAppUninstaller movePathsToTrash:selectedLeftovers];
    }

    if (self.pinStore && [self.pinStore isPinned:path]) {
        [self.pinStore unpinPath:path];
    }
    if ([self.delegate respondsToSelector:@selector(overlayControllerDidRequestAppRescan:)]) {
        [self.delegate overlayControllerDidRequestAppRescan:self];
    }
}

- (void)gridView:(MLGridView *)gridView didChangePage:(NSInteger)page pageCount:(NSInteger)pageCount {
    (void)gridView;
    [self.pageIndicator updateWithPage:page pageCount:pageCount];
}

- (BOOL)gridViewAllowsReorder:(MLGridView *)gridView {
    (void)gridView;
    if (!self.layoutStore.layout) {
        return NO;
    }
    if (![self queryIsEmpty:self.searchField.stringValue]) {
        return NO;
    }
    /* Browse root or inside folder both allow drag. */
    return YES;
}

- (void)gridView:(MLGridView *)gridView didReorderFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    (void)gridView;
    if (self.openFolderId.length > 0) {
        if (![self.layoutStore reorderFolderId:self.openFolderId from:fromIndex to:toIndex]) {
            return;
        }
        [self applyFilterWithQuery:@"" preservePage:YES];
        if (toIndex >= 0) {
            self.gridView.selectedVisibleIndex = toIndex;
        }
        return;
    }
    if (![self.layoutStore moveRootFrom:fromIndex to:toIndex]) {
        return;
    }
    [self applyFilterWithQuery:@"" preservePage:YES];
    if (toIndex >= 0) {
        self.gridView.selectedVisibleIndex = toIndex;
    }
}

- (void)gridView:(MLGridView *)gridView didMergeItem:(NSInteger)fromIndex ontoItem:(NSInteger)toIndex {
    (void)gridView;
    NSString *fid = [self.layoutStore mergeRootAppFrom:fromIndex onto:toIndex];
    if (!fid.length) {
        return;
    }
    NSInteger folderIndex = MIN(fromIndex, toIndex);
    [self applyFilterWithQuery:@"" preservePage:YES];
    if (folderIndex >= 0) {
        self.gridView.selectedVisibleIndex = folderIndex;
        [self.gridView pulseVisibleIndex:folderIndex];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (!self || !self.visible) {
                           return;
                       }
                       [self enterFolderId:fid focusTitle:YES];
                   });
}

- (void)gridView:(MLGridView *)gridView didExtractItemAt:(NSInteger)index {
    (void)gridView;
    if (!self.openFolderId.length) {
        return;
    }
    BOOL gone = NO;
    if (![self.layoutStore extractAppAt:index fromFolderId:self.openFolderId folderGone:&gone]) {
        return;
    }
    if (gone) {
        [self exitFolderSavingTitle:NO];
    } else {
        [self applyFilterWithQuery:@"" preservePage:YES];
    }
}

- (void)gridView:(MLGridView *)gridView didAddItem:(NSInteger)fromIndex toFolderAt:(NSInteger)folderIndex {
    (void)gridView;
    if (![self.layoutStore addRootAppFrom:fromIndex toFolderAt:folderIndex]) {
        return;
    }
    /* Removing a lower-index app shifts the folder left by one. */
    NSInteger pulseIndex = folderIndex;
    if (fromIndex < folderIndex) {
        pulseIndex = folderIndex - 1;
    }
    [self applyFilterWithQuery:@"" preservePage:YES];
    if (pulseIndex >= 0) {
        self.gridView.selectedVisibleIndex = pulseIndex;
        [self.gridView pulseVisibleIndex:pulseIndex];
    }
}

- (void)gridView:(MLGridView *)gridView didActivateFolderId:(NSString *)folderId {
    (void)gridView;
    [self enterFolderId:folderId focusTitle:NO];
}

#pragma mark - MLPageIndicatorDelegate

- (void)pageIndicator:(MLPageIndicator *)indicator didSelectPage:(NSInteger)page {
    (void)indicator;
    [self.gridView goToPage:page];
}

- (void)pageIndicatorDidClickBackground:(MLPageIndicator *)indicator {
    (void)indicator;
    if (self.openFolderId.length > 0) {
        [self exitFolderSavingTitle:YES];
        return;
    }
    [self hide];
}

#pragma mark - MLDismissBackgroundViewDelegate

- (void)dismissBackgroundViewClicked:(MLDismissBackgroundView *)view {
    (void)view;
    if (self.openFolderId.length > 0) {
        [self exitFolderSavingTitle:YES];
        return;
    }
    [self hide];
}

@end
