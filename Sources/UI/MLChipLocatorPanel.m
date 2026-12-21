#import "MLChipLocatorPanel.h"

#import "MLIconCache.h"
#import "MLStrings.h"

#import <QuartzCore/QuartzCore.h>

#include <math.h>

/* Compact Raycast / Spotlight–style metrics */
static const CGFloat kMLLocatorPanelWidth = 420.0;
static const CGFloat kMLLocatorRowHeight = 34.0;
static const CGFloat kMLLocatorHeaderHeight = 20.0;
static const CGFloat kMLLocatorFooterHeight = 32.0;
static const CGFloat kMLLocatorSearchHeight = 30.0;
static const CGFloat kMLLocatorCloseSize = 18.0;
static const CGFloat kMLLocatorCorner = 12.0;
static const CGFloat kMLLocatorPad = 8.0;
static const CGFloat kMLLocatorSearchListGap = 6.0;
static const CGFloat kMLLocatorListCorner = 8.0;
static const CGFloat kMLLocatorListPad = 4.0;
static const CGFloat kMLLocatorSearchCorner = 8.0;
static const CGFloat kMLLocatorSearchIconSize = 14.0;
static const CGFloat kMLLocatorSearchHInset = 28.0; /* left room for magnifier */
static const CGFloat kMLLocatorHintHeight = 22.0;
static const CGFloat kMLLocatorIconSize = 24.0;
static const CGFloat kMLLocatorCloseBtnSize = 20.0;
static const CGFloat kMLLocatorIntercell = 1.0;

@implementation MLChipLocatorRow
@end

/** Vertically centered text for the locator search field. */
@interface MLLocatorSearchFieldCell : NSTextFieldCell
@end

@implementation MLLocatorSearchFieldCell

- (NSRect)titleRectForBounds:(NSRect)rect {
    NSRect r = NSInsetRect(rect, 0, 0);
    r.origin.x += kMLLocatorSearchHInset;
    r.size.width -= kMLLocatorSearchHInset + 6.0;
    CGFloat textH = self.font ? ceil(self.font.boundingRectForFont.size.height) : 15.0;
    CGFloat h = MIN(textH + 2.0, NSHeight(r));
    r.origin.y += floor((NSHeight(r) - h) * 0.5);
    r.size.height = h;
    return r;
}

- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    [super drawInteriorWithFrame:[self titleRectForBounds:cellFrame] inView:controlView];
}

- (void)editWithFrame:(NSRect)aRect
               inView:(NSView *)controlView
               editor:(NSText *)textObj
             delegate:(id)anObject
                event:(NSEvent *)theEvent {
    [super editWithFrame:[self titleRectForBounds:aRect]
                  inView:controlView
                  editor:textObj
                delegate:anObject
                   event:theEvent];
}

- (void)selectWithFrame:(NSRect)aRect
                 inView:(NSView *)controlView
                 editor:(NSText *)textObj
               delegate:(id)anObject
                  start:(NSInteger)selStart
                 length:(NSInteger)selLength {
    [super selectWithFrame:[self titleRectForBounds:aRect]
                    inView:controlView
                    editor:textObj
                  delegate:anObject
                     start:selStart
                    length:selLength];
}

- (NSText *)setUpFieldEditorAttributes:(NSText *)textObj {
    NSText *editor = [super setUpFieldEditorAttributes:textObj];
    if ([editor isKindOfClass:[NSTextView class]]) {
        NSTextView *tv = (NSTextView *)editor;
        tv.focusRingType = NSFocusRingTypeNone;
        tv.drawsBackground = NO;
        tv.backgroundColor = [NSColor clearColor];
    }
    return editor;
}

@end

/** Chrome that drags the panel when clicking non-interactive areas. */
@interface MLChipLocatorChromeView : NSView
@property (nonatomic, weak) NSView *searchField;
@property (nonatomic, weak) NSView *scrollView;
@property (nonatomic, weak) NSView *closeButton;
@property (nonatomic, weak) NSView *listShell;
@end

@implementation MLChipLocatorChromeView
- (void)mouseDown:(NSEvent *)event {
    NSView *content = self.window.contentView;
    NSPoint inContent = [content convertPoint:event.locationInWindow fromView:nil];
    NSView *hit = [content hitTest:inContent];
    BOOL onSearch = (hit == self.searchField || [hit isDescendantOf:self.searchField]);
    BOOL onList = (hit == self.scrollView || [hit isDescendantOf:self.scrollView] ||
                   hit == self.listShell || [hit isDescendantOf:self.listShell]);
    BOOL onClose = (hit == self.closeButton || [hit isDescendantOf:self.closeButton]);
    if (onSearch || onList || onClose) {
        [super mouseDown:event];
        return;
    }
    [self.window performWindowDragWithEvent:event];
}
@end

/**
 * Full-width「显示全部」hit target.
 * No child button (avoids enter/exit flicker between parent and title control).
 */
@interface MLLocatorShowAllRowView : NSView
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, weak) id clickTarget;
@property (nonatomic, assign) SEL clickAction;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
- (void)setTitle:(NSString *)title;
- (void)applyChrome;
@end

@implementation MLLocatorShowAllRowView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (!self) {
        return nil;
    }
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.0;
    self.layer.masksToBounds = YES;
    self.layer.backgroundColor = [[NSColor clearColor] CGColor];

    _label = [[NSTextField alloc] initWithFrame:self.bounds];
    _label.editable = NO;
    _label.selectable = NO;
    _label.bordered = NO;
    _label.drawsBackground = NO;
    _label.alignment = NSTextAlignmentCenter;
    _label.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    _label.textColor = [NSColor systemBlueColor];
    /* Frame is centered in -layout; don't stretch to full row height. */
    _label.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
    [self addSubview:_label];
    return self;
}

- (void)setTitle:(NSString *)title {
    self.label.stringValue = title ?: @"";
}

/** Claim the whole row so the label never becomes the tracking/hit target. */
- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if (!NSPointInRect(local, self.bounds) || self.hidden || self.alphaValue < 0.01) {
        return nil;
    }
    return self;
}

- (void)setHovered:(BOOL)hovered {
    if (_hovered == hovered) {
        return;
    }
    _hovered = hovered;
    [self applyChrome];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) {
        return;
    }
    _pressed = pressed;
    [self applyChrome];
}

- (BOOL)isDarkAppearance {
    if (@available(macOS 10.14, *)) {
        NSAppearanceName name =
            [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[
                NSAppearanceNameAqua, NSAppearanceNameDarkAqua
            ]];
        return [name isEqualToString:NSAppearanceNameDarkAqua];
    }
    return NO;
}

- (void)applyChrome {
    BOOL dark = [self isDarkAppearance];
    CGColorRef fill = [[NSColor clearColor] CGColor];
    if (self.pressed) {
        fill = dark ? [[NSColor colorWithWhite:1.0 alpha:0.14] CGColor]
                    : [[NSColor colorWithWhite:0.0 alpha:0.09] CGColor];
    } else if (self.hovered) {
        fill = dark ? [[NSColor colorWithWhite:1.0 alpha:0.08] CGColor]
                    : [[NSColor colorWithWhite:0.0 alpha:0.05] CGColor];
    }
    self.layer.backgroundColor = fill;
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hovered = YES;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.pressed = NO;
    self.hovered = NO;
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    self.pressed = YES;
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    BOOL inside = NSPointInRect(p, self.bounds);
    self.pressed = NO;
    self.hovered = inside;
    if (inside && self.clickTarget && self.clickAction) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self.clickTarget performSelector:self.clickAction withObject:self];
#pragma clang diagnostic pop
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    /* Keep a single stable area; recreating every pass can synthesize exit/enter flicker. */
    if (self.trackingAreas.count == 1) {
        NSTrackingArea *existing = self.trackingAreas.firstObject;
        if (NSEqualRects(existing.rect, self.bounds)) {
            return;
        }
    }
    for (NSTrackingArea *area in [self.trackingAreas copy]) {
        [self removeTrackingArea:area];
    }
    NSTrackingAreaOptions opts =
        NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:opts
                                                         owner:self
                                                      userInfo:nil]];
}

- (void)layout {
    [super layout];
    /* NSTextField draws top-aligned in a tall frame — size to text and center. */
    CGFloat textH = self.label.font
                        ? ceil(self.label.font.boundingRectForFont.size.height) + 2.0
                        : 14.0;
    CGFloat h = MIN(textH, NSHeight(self.bounds));
    CGFloat y = floor((NSHeight(self.bounds) - h) * 0.5);
    self.label.frame = NSMakeRect(0, y, NSWidth(self.bounds), h);
}
@end

/** Small busy spinner overlaid on a locator row icon. */
@interface MLLocatorBusyBadgeView : NSView
@property (nonatomic, assign) CGFloat phase;
@end

@implementation MLLocatorBusyBadgeView
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect b = self.bounds;
    if (NSWidth(b) < 6 || NSHeight(b) < 6) {
        return;
    }
    NSRect disc = NSInsetRect(b, 1.0, 1.0);
    [[NSColor colorWithCalibratedWhite:0.08 alpha:0.46] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:disc] fill];

    NSRect ring = NSInsetRect(b, 3.5, 3.5);
    if (NSWidth(ring) < 5.0) {
        return;
    }
    [[NSColor colorWithCalibratedWhite:1.0 alpha:0.30] setStroke];
    NSBezierPath *track = [NSBezierPath bezierPathWithOvalInRect:ring];
    track.lineWidth = 1.5;
    [track stroke];

    NSBezierPath *arc = [NSBezierPath bezierPath];
    [arc appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(ring), NSMidY(ring))
                                    radius:NSWidth(ring) * 0.5
                                startAngle:self.phase
                                  endAngle:self.phase + 250.0
                                 clockwise:NO];
    [[NSColor colorWithCalibratedRed:0.25 green:0.62 blue:1.0 alpha:0.98] setStroke];
    arc.lineWidth = 1.6;
    arc.lineCapStyle = NSLineCapStyleRound;
    [arc stroke];
}
@end

@class MLChipLocatorPanel;

@interface MLChipLocatorTableView : NSTableView
@property (nonatomic, weak) MLChipLocatorPanel *locatorPanel;
@end

@interface MLChipLocatorPanel ()
@property (nonatomic, strong) NSVisualEffectView *effectView;
@property (nonatomic, strong) MLChipLocatorChromeView *chrome;
@property (nonatomic, strong) NSView *searchShell;
@property (nonatomic, strong) NSImageView *searchIconView;
@property (nonatomic, strong) NSTextField *searchField;
@property (nonatomic, strong) NSButton *closeButton;
@property (nonatomic, strong) NSView *listShell;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) MLChipLocatorTableView *tableView;
@property (nonatomic, strong) NSTextField *emptyLabel;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, assign, readwrite) BOOL showingAll;
@property (nonatomic, assign) CGFloat busyAnimationPhase;
@property (nonatomic, assign) NSTimeInterval lastShowAllClickAt;
@property (nonatomic, assign) BOOL ignoreNextTableClick; /* ✕ button ate the click */
@property (nonatomic, strong) id windowMoveObserver;
@property (nonatomic, strong) NSTimer *persistOriginTimer;
- (void)handleHoverAtTableRow:(NSInteger)tableRow;
- (void)updateScrollerVisibility;
- (BOOL)isDarkAppearance;
- (NSColor *)listBackgroundColor;
- (NSColor *)searchShellColor;
- (NSColor *)highlightFillColor;
- (nullable NSValue *)savedOriginValue;
- (NSPoint)defaultOriginOnScreen:(NSScreen *)screen contentHeight:(CGFloat)contentH;
- (NSRect)clampedFrame:(NSRect)frame preferringScreen:(NSScreen *)screen;
- (void)schedulePersistFrameOrigin;
@end

static NSString *const kMLLocatorSavedOriginXKey = @"MLChipLocatorPanel.originX";
static NSString *const kMLLocatorSavedOriginYKey = @"MLChipLocatorPanel.originY";
static NSString *const kMLLocatorSavedOriginValidKey = @"MLChipLocatorPanel.originValid";

@implementation MLChipLocatorTableView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in [self.trackingAreas copy]) {
        [self removeTrackingArea:area];
    }
    NSTrackingAreaOptions opts = NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                 NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect |
                                 NSTrackingEnabledDuringMouseDrag;
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:opts
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:p];
    [self.locatorPanel handleHoverAtTableRow:row];
}

- (void)mouseEntered:(NSEvent *)event {
    [self mouseMoved:event];
}
@end

@implementation MLChipLocatorPanel

- (BOOL)isDarkAppearance {
    if (@available(macOS 10.14, *)) {
        NSAppearanceName name =
            [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[
                NSAppearanceNameAqua, NSAppearanceNameDarkAqua
            ]];
        return [name isEqualToString:NSAppearanceNameDarkAqua];
    }
    return NO;
}

- (NSColor *)listBackgroundColor {
    /* Light: solid white card; dark: elevated surface. */
    if ([self isDarkAppearance]) {
        return [NSColor colorWithCalibratedWhite:0.18 alpha:1.0];
    }
    return [NSColor whiteColor];
}

- (NSColor *)searchShellColor {
    if ([self isDarkAppearance]) {
        return [[NSColor labelColor] colorWithAlphaComponent:0.10];
    }
    return [NSColor colorWithCalibratedWhite:0.96 alpha:1.0];
}

- (NSColor *)highlightFillColor {
    if ([self isDarkAppearance]) {
        return [NSColor colorWithCalibratedRed:0.28 green:0.42 blue:0.72 alpha:0.55];
    }
    return [NSColor colorWithCalibratedRed:0.90 green:0.93 blue:0.99 alpha:1.0];
}

- (instancetype)initPanel {
    NSRect content = NSMakeRect(0, 0, kMLLocatorPanelWidth, 320);
    /* Do NOT use NonactivatingPanel — search field must be able to become key. */
    self = [super initWithContentRect:content
                            styleMask:NSWindowStyleMaskBorderless
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (!self) {
        return nil;
    }
    self.opaque = NO;
    self.backgroundColor = [NSColor clearColor];
    self.hasShadow = YES;
    self.level = NSStatusWindowLevel + 1;
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                              NSWindowCollectionBehaviorFullScreenAuxiliary |
                              NSWindowCollectionBehaviorTransient;
    self.releasedWhenClosed = NO;
    self.hidesOnDeactivate = NO;
    self.becomesKeyOnlyIfNeeded = NO;
    self.animationBehavior = NSWindowAnimationBehaviorUtilityWindow;
    self.movableByWindowBackground = YES;
    self.title = @"Chip Locator";
    self.accessibilityRole = NSAccessibilityWindowRole;
    self.accessibilityLabel = @"Chip Locator";

    _rows = @[];
    _highlightedCandidateIndex = 0;
    _query = @"";
    _showingAll = NO;

    /*
     * Transparent root content view so pixels outside the rounded card stay
     * clear (NSVisualEffectView as contentView leaves opaque square corners).
     */
    NSView *root = [[NSView alloc] initWithFrame:content];
    root.wantsLayer = YES;
    root.layer.backgroundColor = [[NSColor clearColor] CGColor];
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    /* Soft popover chrome — not the heavy Sidebar gray from the screenshot. */
    _effectView = [[NSVisualEffectView alloc] initWithFrame:content];
    _effectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _effectView.material = NSVisualEffectMaterialPopover;
    _effectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _effectView.state = NSVisualEffectStateActive;
    _effectView.wantsLayer = YES;
    _effectView.layer.cornerRadius = kMLLocatorCorner;
    _effectView.layer.masksToBounds = YES;
    if (@available(macOS 10.14, *)) {
        _effectView.layer.cornerCurve = kCACornerCurveContinuous;
    }
    [self applyRoundedMaskToEffectView];

    NSView *border = [[NSView alloc] initWithFrame:_effectView.bounds];
    border.identifier = @"locatorBorder";
    border.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    border.wantsLayer = YES;
    border.layer.cornerRadius = kMLLocatorCorner;
    if (@available(macOS 10.14, *)) {
        border.layer.cornerCurve = kCACornerCurveContinuous;
    }
    border.layer.borderWidth = 0.5;
    border.layer.borderColor = [[NSColor colorWithWhite:0.0 alpha:0.12] CGColor];
    border.layer.masksToBounds = YES;
    [_effectView addSubview:border];

    _chrome = [[MLChipLocatorChromeView alloc] initWithFrame:content];
    _chrome.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    CGFloat contentInnerW = kMLLocatorPanelWidth - kMLLocatorPad * 2;
    CGFloat searchY = content.size.height - kMLLocatorPad - kMLLocatorSearchHeight;

    _searchShell = [[NSView alloc] initWithFrame:NSMakeRect(kMLLocatorPad, searchY,
                                                            contentInnerW, kMLLocatorSearchHeight)];
    _searchShell.wantsLayer = YES;
    _searchShell.layer.cornerRadius = kMLLocatorSearchCorner;
    _searchShell.layer.masksToBounds = YES;
    _searchShell.layer.backgroundColor = [[self searchShellColor] CGColor];

    _searchIconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _searchIconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSImage *mag = [NSImage imageWithSystemSymbolName:@"magnifyingglass"
                             accessibilityDescription:nil];
    if (mag) {
        NSImageSymbolConfiguration *cfg =
            [NSImageSymbolConfiguration configurationWithPointSize:12
                                                            weight:NSFontWeightMedium];
        _searchIconView.image = [mag imageWithSymbolConfiguration:cfg];
        _searchIconView.contentTintColor = [NSColor tertiaryLabelColor];
    }
    [_searchShell addSubview:_searchIconView];

    _searchField = [[NSTextField alloc] initWithFrame:_searchShell.bounds];
    _searchField.cell = [[MLLocatorSearchFieldCell alloc] init];
    _searchField.placeholderString = [MLStrings t:@"locator.search_placeholder"];
    _searchField.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    _searchField.editable = YES;
    _searchField.selectable = YES;
    _searchField.bezeled = NO;
    _searchField.bordered = NO;
    _searchField.drawsBackground = NO;
    _searchField.backgroundColor = [NSColor clearColor];
    _searchField.focusRingType = NSFocusRingTypeNone;
    _searchField.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _searchField.delegate = self;
    [_searchShell addSubview:_searchField];
    [_chrome addSubview:_searchShell];

    _closeButton = [NSButton buttonWithTitle:@""
                                     target:self
                                     action:@selector(closeClicked:)];
    _closeButton.bezelStyle = NSBezelStyleInline;
    _closeButton.bordered = NO;
    _closeButton.image = [NSImage imageWithSystemSymbolName:@"xmark"
                                   accessibilityDescription:@"Close"];
    if (!_closeButton.image) {
        _closeButton.title = @"✕";
        _closeButton.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    } else {
        NSImageSymbolConfiguration *cfg =
            [NSImageSymbolConfiguration configurationWithPointSize:11
                                                            weight:NSFontWeightMedium];
        _closeButton.image = [_closeButton.image imageWithSymbolConfiguration:cfg];
    }
    _closeButton.imagePosition = NSImageOnly;
    _closeButton.contentTintColor = [NSColor tertiaryLabelColor];
    _closeButton.toolTip = [MLStrings t:@"locator.close"];
    _closeButton.frame = NSMakeRect(0, 0, kMLLocatorCloseSize, kMLLocatorCloseSize);
    [_chrome addSubview:_closeButton];

    /* White (or dark elevated) list card. */
    _listShell = [[NSView alloc] initWithFrame:NSZeroRect];
    _listShell.wantsLayer = YES;
    _listShell.layer.cornerRadius = kMLLocatorListCorner;
    _listShell.layer.masksToBounds = YES;
    _listShell.layer.backgroundColor = [[self listBackgroundColor] CGColor];
    [_chrome addSubview:_listShell];

    _tableView = [[MLChipLocatorTableView alloc] initWithFrame:NSZeroRect];
    _tableView.locatorPanel = self;
    _tableView.headerView = nil;
    _tableView.rowHeight = kMLLocatorRowHeight;
    _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _tableView.allowsEmptySelection = YES;
    _tableView.allowsMultipleSelection = NO;
    _tableView.backgroundColor = [NSColor clearColor];
    _tableView.intercellSpacing = NSMakeSize(0, kMLLocatorIntercell);
    _tableView.delegate = self;
    _tableView.dataSource = self;
    _tableView.target = self;
    _tableView.action = @selector(tableClicked:);
    _tableView.doubleAction = @selector(tableDoubleClicked:);
    if (@available(macOS 11.0, *)) {
        _tableView.style = NSTableViewStylePlain;
    }
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"row"];
    col.width = contentInnerW;
    [_tableView addTableColumn:col];

    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.documentView = _tableView;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;
    _scrollView.scrollerStyle = NSScrollerStyleOverlay;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = NO;
    _scrollView.backgroundColor = [NSColor clearColor];
    /* Default: no vertical scroller until content overflows (see updateScrollerVisibility). */
    _scrollView.verticalScrollElasticity = NSScrollElasticityAutomatic;
    [_listShell addSubview:_scrollView];

    _emptyLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _emptyLabel.editable = NO;
    _emptyLabel.bordered = NO;
    _emptyLabel.drawsBackground = NO;
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
    _emptyLabel.textColor = [NSColor secondaryLabelColor];
    _emptyLabel.hidden = YES;
    [_listShell addSubview:_emptyLabel];

    _hintLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _hintLabel.editable = NO;
    _hintLabel.bordered = NO;
    _hintLabel.drawsBackground = NO;
    _hintLabel.alignment = NSTextAlignmentCenter;
    _hintLabel.font = [NSFont systemFontOfSize:10 weight:NSFontWeightRegular];
    _hintLabel.textColor = [NSColor tertiaryLabelColor];
    _hintLabel.stringValue = [MLStrings t:@"locator.hint_keys"];
    [_chrome addSubview:_hintLabel];

    _chrome.searchField = _searchShell;
    _chrome.scrollView = _scrollView;
    _chrome.closeButton = _closeButton;
    _chrome.listShell = _listShell;

    [_effectView addSubview:_chrome];
    [root addSubview:_effectView];
    self.contentView = root;
    [self layoutSubviewsForHeight:320];
    [self invalidateShadow];

    __weak typeof(self) weakSelf = self;
    _windowMoveObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidMoveNotification
                                                          object:self
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          __strong typeof(weakSelf) self = weakSelf;
                                                          if (!self || !self.isVisible) {
                                                              return;
                                                          }
                                                          [self schedulePersistFrameOrigin];
                                                      }];
    return self;
}

- (void)dealloc {
    if (_windowMoveObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_windowMoveObserver];
        _windowMoveObserver = nil;
    }
    [_persistOriginTimer invalidate];
}

/** Stretchable rounded mask so vibrancy + window alpha clear outside corners. */
- (void)applyRoundedMaskToEffectView {
    CGFloat r = kMLLocatorCorner;
    CGFloat edge = r * 2.0 + 1.0;
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(edge, edge)];
    [img lockFocus];
    [[NSColor blackColor] set];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, edge, edge)
                                     xRadius:r
                                     yRadius:r] fill];
    [img unlockFocus];
    img.capInsets = NSEdgeInsetsMake(r, r, r, r);
    img.resizingMode = NSImageResizingModeStretch;
    self.effectView.maskImage = img;
}

- (void)closeClicked:(id)sender {
    (void)sender;
    [self.locatorDelegate chipLocatorPanelDidCancel:self];
}

- (void)tickBusyAnimation {
    BOOL anyBusy = NO;
    for (MLChipLocatorRow *r in self.rows) {
        if (r.busy && !r.isSectionHeader && !r.isShowAllFooter && !r.isEmptyPlaceholder) {
            anyBusy = YES;
            break;
        }
    }
    if (!anyBusy) {
        return;
    }
    self.busyAnimationPhase = fmod(self.busyAnimationPhase + 24.0, 360.0);
    [self.tableView reloadData];
}

- (BOOL)canBecomeKeyWindow {
    return YES;
}

- (BOOL)canBecomeMainWindow {
    return NO;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (void)setShowingAll:(BOOL)showingAll {
    _showingAll = showingAll;
}

- (void)setQuery:(NSString *)query {
    _query = [query copy] ?: @"";
    if (![self.searchField.stringValue isEqualToString:_query]) {
        self.searchField.stringValue = _query;
    }
}

- (void)setRows:(NSArray<MLChipLocatorRow *> *)rows {
    _rows = [rows copy] ?: @[];
    [self.tableView reloadData];
    [self scrollHighlightVisible];
    [self updateScrollerVisibility];
}

- (void)updateEmptyMessage:(NSString *)message {
    if (message.length == 0) {
        self.emptyLabel.hidden = YES;
        self.emptyLabel.stringValue = @"";
        return;
    }
    self.emptyLabel.stringValue = message;
    self.emptyLabel.hidden = NO;
}

- (CGFloat)intrinsicListContentHeight {
    NSUInteger n = self.rows.count;
    if (n == 0) {
        return kMLLocatorRowHeight * 3;
    }
    CGFloat listH = 0;
    for (MLChipLocatorRow *row in self.rows) {
        if (row.isSectionHeader) {
            listH += kMLLocatorHeaderHeight;
        } else if (row.isShowAllFooter) {
            listH += kMLLocatorFooterHeight;
        } else {
            listH += kMLLocatorRowHeight;
        }
    }
    if (n > 1) {
        listH += (CGFloat)(n - 1) * kMLLocatorIntercell;
    }
    return listH;
}

- (NSPoint)defaultOriginOnScreen:(NSScreen *)screen contentHeight:(CGFloat)contentH {
    NSRect vis = screen.visibleFrame;
    CGFloat x = NSMinX(vis) + floor((NSWidth(vis) - kMLLocatorPanelWidth) * 0.5);
    /* True vertical center of the visible frame (was 0.72 top anchor → felt low). */
    CGFloat y = NSMinY(vis) + floor((NSHeight(vis) - contentH) * 0.5);
    return NSMakePoint(x, y);
}

- (NSValue *)savedOriginValue {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if (![ud boolForKey:kMLLocatorSavedOriginValidKey]) {
        return nil;
    }
    CGFloat x = [ud doubleForKey:kMLLocatorSavedOriginXKey];
    CGFloat y = [ud doubleForKey:kMLLocatorSavedOriginYKey];
    return [NSValue valueWithPoint:NSMakePoint(x, y)];
}

- (NSRect)clampedFrame:(NSRect)frame preferringScreen:(NSScreen *)screen {
    NSScreen *best = screen;
    NSPoint probe = NSMakePoint(NSMidX(frame), NSMidY(frame));
    for (NSScreen *s in NSScreen.screens) {
        if (NSPointInRect(probe, s.frame)) {
            best = s;
            break;
        }
    }
    if (!best) {
        best = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    }
    if (!best) {
        return frame;
    }
    NSRect vis = best.visibleFrame;
    const CGFloat margin = 8.0;
    /* Keep enough of the panel on-screen that search + a few rows remain usable. */
    CGFloat minVisibleH = MIN(NSHeight(frame), 120.0);
    CGFloat minVisibleW = MIN(NSWidth(frame), 160.0);
    if (NSMaxX(frame) < NSMinX(vis) + minVisibleW) {
        frame.origin.x = NSMinX(vis) + margin;
    }
    if (NSMinX(frame) > NSMaxX(vis) - minVisibleW) {
        frame.origin.x = NSMaxX(vis) - NSWidth(frame) - margin;
    }
    if (NSMaxY(frame) < NSMinY(vis) + minVisibleH) {
        frame.origin.y = NSMinY(vis) + margin;
    }
    if (NSMinY(frame) > NSMaxY(vis) - minVisibleH) {
        frame.origin.y = NSMaxY(vis) - NSHeight(frame) - margin;
    }
    if (NSMinX(frame) < NSMinX(vis) + margin) {
        frame.origin.x = NSMinX(vis) + margin;
    }
    if (NSMaxX(frame) > NSMaxX(vis) - margin) {
        frame.origin.x = NSMaxX(vis) - NSWidth(frame) - margin;
    }
    if (NSMinY(frame) < NSMinY(vis) + margin) {
        frame.origin.y = NSMinY(vis) + margin;
    }
    if (NSMaxY(frame) > NSMaxY(vis) - margin) {
        frame.origin.y = NSMaxY(vis) - NSHeight(frame) - margin;
    }
    return frame;
}

- (void)layoutForScreen:(NSScreen *)screen {
    if (!screen) {
        screen = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    }
    if (!screen) {
        return;
    }
    NSRect vis = screen.visibleFrame;
    CGFloat maxH = floor(vis.size.height * 0.65);
    CGFloat contentH = [self preferredContentHeightCappedAt:maxH];
    NSPoint origin = [self defaultOriginOnScreen:screen contentHeight:contentH];
    NSValue *saved = [self savedOriginValue];
    if (saved) {
        NSPoint p = saved.pointValue;
        NSRect trial = NSMakeRect(p.x, p.y, kMLLocatorPanelWidth, contentH);
        /* Accept saved origin only if the panel center still lands on some display. */
        NSPoint mid = NSMakePoint(NSMidX(trial), NSMidY(trial));
        BOOL onAny = NO;
        for (NSScreen *s in NSScreen.screens) {
            if (NSPointInRect(mid, s.visibleFrame) || NSPointInRect(mid, s.frame)) {
                onAny = YES;
                break;
            }
        }
        if (onAny) {
            origin = p;
        }
    }
    NSRect frame = NSMakeRect(origin.x, origin.y, kMLLocatorPanelWidth, contentH);
    frame = [self clampedFrame:frame preferringScreen:screen];
    [self setFrame:frame display:YES];
    [self layoutSubviewsForHeight:contentH];
}

- (void)schedulePersistFrameOrigin {
    [self.persistOriginTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.persistOriginTimer =
        [NSTimer scheduledTimerWithTimeInterval:0.25
                                        repeats:NO
                                          block:^(__unused NSTimer *timer) {
                                              __strong typeof(weakSelf) self = weakSelf;
                                              [self persistFrameOrigin];
                                          }];
}

- (void)persistFrameOrigin {
    [self.persistOriginTimer invalidate];
    self.persistOriginTimer = nil;
    NSRect f = self.frame;
    if (NSWidth(f) < 10 || NSHeight(f) < 10) {
        return;
    }
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setDouble:f.origin.x forKey:kMLLocatorSavedOriginXKey];
    [ud setDouble:f.origin.y forKey:kMLLocatorSavedOriginYKey];
    [ud setBool:YES forKey:kMLLocatorSavedOriginValidKey];
}

- (CGFloat)preferredContentHeightCappedAt:(CGFloat)maxH {
    CGFloat listH = [self intrinsicListContentHeight];
    CGFloat listChrome = kMLLocatorListPad * 2;
    CGFloat h = kMLLocatorPad + kMLLocatorSearchHeight + kMLLocatorSearchListGap + listChrome +
                listH + kMLLocatorSearchListGap + kMLLocatorHintHeight + kMLLocatorPad;
    return MIN(MAX(h, 140), maxH);
}

- (void)layoutSubviewsForHeight:(CGFloat)height {
    NSRect bounds = NSMakeRect(0, 0, kMLLocatorPanelWidth, height);
    self.contentView.frame = bounds;
    self.effectView.frame = bounds;
    self.chrome.frame = bounds;
    [self applyRoundedMaskToEffectView];

    CGFloat innerW = kMLLocatorPanelWidth - kMLLocatorPad * 2;
    CGFloat closeGap = 6.0;
    CGFloat searchY = height - kMLLocatorPad - kMLLocatorSearchHeight;
    CGFloat searchW = innerW - kMLLocatorCloseSize - closeGap;

    self.searchShell.frame = NSMakeRect(kMLLocatorPad, searchY, searchW, kMLLocatorSearchHeight);
    self.searchField.frame = self.searchShell.bounds;
    self.searchShell.layer.backgroundColor = [[self searchShellColor] CGColor];
    CGFloat iconY = floor((kMLLocatorSearchHeight - kMLLocatorSearchIconSize) * 0.5);
    self.searchIconView.frame =
        NSMakeRect(9, iconY, kMLLocatorSearchIconSize, kMLLocatorSearchIconSize);

    CGFloat closeY = searchY + floor((kMLLocatorSearchHeight - kMLLocatorCloseSize) * 0.5);
    self.closeButton.frame =
        NSMakeRect(kMLLocatorPad + searchW + closeGap, closeY, kMLLocatorCloseSize, kMLLocatorCloseSize);

    self.hintLabel.stringValue = [MLStrings t:@"locator.hint_keys"];
    self.hintLabel.frame =
        NSMakeRect(kMLLocatorPad, kMLLocatorPad, innerW, kMLLocatorHintHeight);

    CGFloat listBottom = kMLLocatorPad + kMLLocatorHintHeight + kMLLocatorSearchListGap;
    CGFloat listTop = searchY - kMLLocatorSearchListGap;
    CGFloat listH = listTop - listBottom;
    self.listShell.frame = NSMakeRect(kMLLocatorPad, listBottom, innerW, listH);
    self.listShell.layer.backgroundColor = [[self listBackgroundColor] CGColor];

    CGFloat scrollPad = kMLLocatorListPad;
    self.scrollView.frame =
        NSMakeRect(scrollPad, scrollPad, innerW - scrollPad * 2, listH - scrollPad * 2);
    self.emptyLabel.frame = NSInsetRect(self.scrollView.frame, 4, 4);

    NSTableColumn *col = self.tableView.tableColumns.firstObject;
    col.width = NSWidth(self.scrollView.frame);
    [self updateScrollerVisibility];
    [self invalidateShadow];
}

- (void)updateScrollerVisibility {
    CGFloat contentH = [self intrinsicListContentHeight];
    CGFloat viewH = NSHeight(self.scrollView.contentView.bounds);
    if (viewH < 1) {
        viewH = NSHeight(self.scrollView.frame);
    }
    BOOL needsScroll = contentH > viewH + 0.5;
    /*
     * Default open (≤10 rows): panel height fits content → no scrollbar.
     * After「显示全部」or when capped by screen height → overlay scroller only.
     */
    self.scrollView.hasVerticalScroller = needsScroll;
    self.scrollView.scrollerStyle = NSScrollerStyleOverlay;
    self.scrollView.autohidesScrollers = YES;
    if (!needsScroll) {
        /* Pin to top so a leftover scroller thumb never shows. */
        [self.tableView scrollRowToVisible:0];
    }
}

- (void)reloadListKeepingHighlight:(BOOL)keep {
    (void)keep;
    CGFloat maxH = self.screen.visibleFrame.size.height * 0.65;
    CGFloat contentH = [self preferredContentHeightCappedAt:maxH];
    NSRect f = self.frame;
    /* Keep top edge stable when height changes (resize downward). */
    CGFloat top = NSMaxY(f);
    f.size.height = contentH;
    f.origin.y = top - contentH;
    f = [self clampedFrame:f preferringScreen:self.screen];
    [self setFrame:f display:YES];
    [self layoutSubviewsForHeight:contentH];
    [self.tableView reloadData];
    [self scrollHighlightVisible];
    [self updateScrollerVisibility];
}

- (void)focusSearchField {
    [NSApp activateIgnoringOtherApps:YES];
    [self makeKeyAndOrderFront:nil];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        [self makeKeyAndOrderFront:nil];
        [self makeFirstResponder:self.searchField];
        NSText *editor = [self fieldEditor:YES forObject:self.searchField];
        if ([editor isKindOfClass:[NSTextView class]]) {
            NSTextView *tv = (NSTextView *)editor;
            tv.focusRingType = NSFocusRingTypeNone;
            NSUInteger len = tv.string.length;
            tv.selectedRange = NSMakeRange(len, 0);
        }
    });
}

- (void)handleHoverAtTableRow:(NSInteger)tableRow {
    if (tableRow < 0 || tableRow >= (NSInteger)self.rows.count) {
        return;
    }
    MLChipLocatorRow *r = self.rows[(NSUInteger)tableRow];
    if (r.isSectionHeader || r.isShowAllFooter || r.isEmptyPlaceholder) {
        return;
    }
    if (r.candidateIndex < 0) {
        return;
    }
    if (r.candidateIndex == self.highlightedCandidateIndex) {
        return;
    }
    self.highlightedCandidateIndex = r.candidateIndex;
    [self.tableView reloadData];
    [self.locatorDelegate chipLocatorPanel:self didHoverCandidateIndex:r.candidateIndex];
}

- (void)scrollHighlightVisible {
    NSInteger tableRow = [self tableRowForCandidateIndex:self.highlightedCandidateIndex];
    if (tableRow >= 0 && tableRow < (NSInteger)self.rows.count) {
        [self.tableView scrollRowToVisible:tableRow];
        [self.tableView reloadData];
    }
}

- (NSInteger)tableRowForCandidateIndex:(NSInteger)candIdx {
    if (candIdx < 0) {
        return -1;
    }
    for (NSInteger i = 0; i < (NSInteger)self.rows.count; i++) {
        MLChipLocatorRow *r = self.rows[(NSUInteger)i];
        if (!r.isSectionHeader && !r.isShowAllFooter && !r.isEmptyPlaceholder &&
            r.candidateIndex == candIdx) {
            return i;
        }
    }
    return -1;
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.rows.count;
}

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    (void)tableView;
    if (row < 0 || row >= (NSInteger)self.rows.count) {
        return kMLLocatorRowHeight;
    }
    MLChipLocatorRow *r = self.rows[(NSUInteger)row];
    if (r.isSectionHeader) {
        return kMLLocatorHeaderHeight;
    }
    if (r.isShowAllFooter) {
        return kMLLocatorFooterHeight;
    }
    return kMLLocatorRowHeight;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    (void)tableView;
    (void)row;
    return NO;
}

- (NSView *)tableView:(NSTableView *)tableView
    viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    (void)tableColumn;
    if (row < 0 || row >= (NSInteger)self.rows.count) {
        return nil;
    }
    MLChipLocatorRow *r = self.rows[(NSUInteger)row];
    if (r.isSectionHeader) {
        NSTextField *lab = [tableView makeViewWithIdentifier:@"hdr" owner:self];
        if (!lab) {
            lab = [[NSTextField alloc] initWithFrame:NSZeroRect];
            lab.identifier = @"hdr";
            lab.editable = NO;
            lab.bordered = NO;
            lab.drawsBackground = NO;
            lab.font = [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold];
            lab.textColor = [NSColor tertiaryLabelColor];
        }
        lab.stringValue = r.headerTitle ?: @"";
        return lab;
    }
    if (r.isShowAllFooter) {
        MLLocatorShowAllRowView *rowView = [tableView makeViewWithIdentifier:@"all" owner:self];
        if (!rowView) {
            rowView = [[MLLocatorShowAllRowView alloc]
                initWithFrame:NSMakeRect(0, 0, NSWidth(tableView.bounds), kMLLocatorFooterHeight)];
            rowView.identifier = @"all";
            rowView.clickTarget = self;
            rowView.clickAction = @selector(showAllClicked:);
        }
        NSString *title = nil;
        if (self.showingAll) {
            title = [MLStrings t:@"locator.show_less"];
        } else if (r.remainingHiddenCount > 0) {
            title = [NSString stringWithFormat:[MLStrings t:@"locator.show_all_fmt"],
                                               (unsigned long)r.remainingHiddenCount];
        } else {
            title = [MLStrings t:@"locator.show_all"];
        }
        [rowView setTitle:title];
        return rowView;
    }
    if (r.isEmptyPlaceholder) {
        NSTextField *lab = [tableView makeViewWithIdentifier:@"empty" owner:self];
        if (!lab) {
            lab = [[NSTextField alloc] initWithFrame:NSZeroRect];
            lab.identifier = @"empty";
            lab.editable = NO;
            lab.bordered = NO;
            lab.drawsBackground = NO;
            lab.alignment = NSTextAlignmentCenter;
            lab.font = [NSFont systemFontOfSize:12];
            lab.textColor = [NSColor secondaryLabelColor];
        }
        lab.stringValue = r.title ?: @"";
        return lab;
    }

    NSView *cell = [tableView makeViewWithIdentifier:@"cand" owner:self];
    NSImageView *iconView = nil;
    MLLocatorBusyBadgeView *busyBadge = nil;
    NSTextField *titleField = nil;
    NSTextField *subField = nil;
    NSButton *closeBtn = nil;
    NSView *hl = nil;
    if (!cell) {
        cell = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, kMLLocatorRowHeight)];
        cell.identifier = @"cand";
        cell.wantsLayer = YES;

        hl = [[NSView alloc] initWithFrame:NSZeroRect];
        hl.identifier = @"hl";
        hl.wantsLayer = YES;
        hl.layer.cornerRadius = 6.0;
        hl.layer.backgroundColor = [[self highlightFillColor] CGColor];
        hl.hidden = YES;
        [cell addSubview:hl];

        iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        iconView.identifier = @"icon";
        iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [cell addSubview:iconView];

        busyBadge = [[MLLocatorBusyBadgeView alloc] initWithFrame:NSZeroRect];
        busyBadge.identifier = @"busy";
        busyBadge.hidden = YES;
        [cell addSubview:busyBadge];

        titleField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        titleField.identifier = @"title";
        titleField.editable = NO;
        titleField.bordered = NO;
        titleField.drawsBackground = NO;
        titleField.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
        titleField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:titleField];

        subField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        subField.identifier = @"sub";
        subField.editable = NO;
        subField.bordered = NO;
        subField.drawsBackground = NO;
        subField.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
        subField.textColor = [NSColor secondaryLabelColor];
        subField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:subField];

        closeBtn = [NSButton buttonWithTitle:@""
                                     target:self
                                     action:@selector(closeItemClicked:)];
        closeBtn.identifier = @"close";
        closeBtn.bezelStyle = NSBezelStyleInline;
        closeBtn.bordered = NO;
        closeBtn.imagePosition = NSImageOnly;
        NSImage *xmark = [NSImage imageWithSystemSymbolName:@"xmark"
                                   accessibilityDescription:nil];
        if (xmark) {
            NSImageSymbolConfiguration *cfg =
                [NSImageSymbolConfiguration configurationWithPointSize:10
                                                                weight:NSFontWeightMedium];
            closeBtn.image = [xmark imageWithSymbolConfiguration:cfg];
        } else {
            closeBtn.title = @"✕";
            closeBtn.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
        }
        closeBtn.contentTintColor = [NSColor tertiaryLabelColor];
        [cell addSubview:closeBtn];
    } else {
        for (NSView *v in cell.subviews) {
            if ([v.identifier isEqualToString:@"hl"]) {
                hl = v;
            } else if ([v.identifier isEqualToString:@"icon"]) {
                iconView = (NSImageView *)v;
            } else if ([v.identifier isEqualToString:@"busy"]) {
                busyBadge = (MLLocatorBusyBadgeView *)v;
            } else if ([v.identifier isEqualToString:@"title"]) {
                titleField = (NSTextField *)v;
            } else if ([v.identifier isEqualToString:@"sub"]) {
                subField = (NSTextField *)v;
            } else if ([v.identifier isEqualToString:@"close"]) {
                closeBtn = (NSButton *)v;
            }
        }
        if (!busyBadge) {
            busyBadge = [[MLLocatorBusyBadgeView alloc] initWithFrame:NSZeroRect];
            busyBadge.identifier = @"busy";
            busyBadge.hidden = YES;
            [cell addSubview:busyBadge];
        }
        if (!closeBtn) {
            closeBtn = [NSButton buttonWithTitle:@""
                                         target:self
                                         action:@selector(closeItemClicked:)];
            closeBtn.identifier = @"close";
            closeBtn.bezelStyle = NSBezelStyleInline;
            closeBtn.bordered = NO;
            closeBtn.imagePosition = NSImageOnly;
            NSImage *xmark = [NSImage imageWithSystemSymbolName:@"xmark"
                                       accessibilityDescription:nil];
            if (xmark) {
                NSImageSymbolConfiguration *cfg =
                    [NSImageSymbolConfiguration configurationWithPointSize:10
                                                                    weight:NSFontWeightMedium];
                closeBtn.image = [xmark imageWithSymbolConfiguration:cfg];
            } else {
                closeBtn.title = @"✕";
                closeBtn.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
            }
            closeBtn.contentTintColor = [NSColor tertiaryLabelColor];
            [cell addSubview:closeBtn];
        }
    }

    NSRect b = cell.bounds;
    if (NSWidth(b) < 10) {
        b = NSMakeRect(0, 0, NSWidth(tableView.bounds), kMLLocatorRowHeight);
    }
    hl.frame = NSInsetRect(b, 1, 0.5);
    BOOL highlighted = (r.candidateIndex == self.highlightedCandidateIndex);
    hl.hidden = !highlighted;
    if (highlighted) {
        hl.layer.backgroundColor = [[self highlightFillColor] CGColor];
    }

    CGFloat iconPad = 6.0;
    NSRect iconRect = NSMakeRect(iconPad,
                                 floor((kMLLocatorRowHeight - kMLLocatorIconSize) * 0.5),
                                 kMLLocatorIconSize, kMLLocatorIconSize);
    iconView.frame = iconRect;
    busyBadge.frame = iconRect;
    busyBadge.phase = self.busyAnimationPhase;
    busyBadge.hidden = !r.busy;
    if (r.busy) {
        [busyBadge setNeedsDisplay:YES];
    }

    CGFloat closePad = 4.0;
    CGFloat closeY = floor((kMLLocatorRowHeight - kMLLocatorCloseBtnSize) * 0.5);
    closeBtn.frame = NSMakeRect(NSWidth(b) - closePad - kMLLocatorCloseBtnSize, closeY,
                                kMLLocatorCloseBtnSize, kMLLocatorCloseBtnSize);
    closeBtn.hidden = !r.canClose;
    closeBtn.tag = r.candidateIndex;
    closeBtn.toolTip = r.canClose
                           ? (r.closeToolTip.length > 0 ? r.closeToolTip
                                                        : [MLStrings t:@"locator.close_item"])
                           : nil;
    closeBtn.contentTintColor =
        highlighted ? [NSColor secondaryLabelColor] : [NSColor tertiaryLabelColor];

    CGFloat textX = NSMaxX(iconRect) + 8.0;
    CGFloat textRight = r.canClose ? (NSMinX(closeBtn.frame) - 6.0) : (NSWidth(b) - 8.0);
    CGFloat textW = MAX(40.0, textRight - textX);
    titleField.frame = NSMakeRect(textX, 15, textW, 15);
    subField.frame = NSMakeRect(textX, 2, textW, 13);
    titleField.stringValue = r.title ?: @"";
    if (r.busy) {
        NSString *base = r.subtitle.length > 0 ? r.subtitle : @"";
        NSString *busyTag = [MLStrings t:@"locator.subtitle_busy"];
        subField.stringValue = base.length > 0
                                   ? [NSString stringWithFormat:@"%@ · %@", base, busyTag]
                                   : busyTag;
    } else {
        subField.stringValue = r.subtitle ?: @"";
    }

    NSImage *img = nil;
    if (r.iconPath.length > 0 && self.iconCache) {
        img = [self.iconCache cachedIconForPath:r.iconPath];
        if (!img) {
            img = [self.iconCache slimIconForPath:r.iconPath pointSize:28.0];
        }
    }
    iconView.image = img;
    return cell;
}

- (void)closeItemClicked:(NSButton *)sender {
    NSInteger idx = sender.tag;
    if (idx < 0) {
        return;
    }
    /* Prevent the same mouse-up from also activating the row via table action. */
    self.ignoreNextTableClick = YES;
    [self.locatorDelegate chipLocatorPanel:self didClickCloseCandidateIndex:idx];
}

- (void)tableClicked:(id)sender {
    (void)sender;
    if (self.ignoreNextTableClick) {
        self.ignoreNextTableClick = NO;
        return;
    }
    NSInteger row = self.tableView.clickedRow;
    if (row < 0 || row >= (NSInteger)self.rows.count) {
        return;
    }
    MLChipLocatorRow *r = self.rows[(NSUInteger)row];
    if (r.isShowAllFooter) {
        [self.locatorDelegate chipLocatorPanelDidClickShowAll:self];
        return;
    }
    if (r.isSectionHeader || r.isEmptyPlaceholder) {
        return;
    }
    [self.locatorDelegate chipLocatorPanel:self didClickRow:r.candidateIndex];
}

- (void)tableDoubleClicked:(id)sender {
    [self tableClicked:sender];
}

- (void)showAllClicked:(id)sender {
    (void)sender;
    /* Row view + table action can both fire; ignore the duplicate within a tick. */
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    if (now - self.lastShowAllClickAt < 0.15) {
        return;
    }
    self.lastShowAllClickAt = now;
    [self.locatorDelegate chipLocatorPanelDidClickShowAll:self];
}

#pragma mark - Search + keys

- (void)controlTextDidChange:(NSNotification *)obj {
    (void)obj;
    self.query = self.searchField.stringValue ?: @"";
    [self.locatorDelegate chipLocatorPanelQueryDidChange:self];
}

- (BOOL)control:(NSControl *)control
       textView:(NSTextView *)textView
doCommandBySelector:(SEL)commandSelector {
    (void)control;
    if (textView.markedRange.length > 0) {
        return NO;
    }
    if (commandSelector == @selector(moveDown:) ||
        commandSelector == @selector(moveDownAndModifySelection:)) {
        [self.locatorDelegate chipLocatorPanel:self didMoveHighlightBy:1];
        return YES;
    }
    if (commandSelector == @selector(moveUp:) ||
        commandSelector == @selector(moveUpAndModifySelection:)) {
        [self.locatorDelegate chipLocatorPanel:self didMoveHighlightBy:-1];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:) ||
        commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        [self.locatorDelegate chipLocatorPanelDidConfirm:self];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        [self.locatorDelegate chipLocatorPanelDidCancel:self];
        return YES;
    }
    return NO;
}

- (void)keyDown:(NSEvent *)event {
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length == 1) {
        unichar c = [chars characterAtIndex:0];
        if (c == 27) {
            [self.locatorDelegate chipLocatorPanelDidCancel:self];
            return;
        }
        if (c == NSUpArrowFunctionKey) {
            [self.locatorDelegate chipLocatorPanel:self didMoveHighlightBy:-1];
            return;
        }
        if (c == NSDownArrowFunctionKey) {
            [self.locatorDelegate chipLocatorPanel:self didMoveHighlightBy:1];
            return;
        }
        if (c == NSCarriageReturnCharacter || c == NSEnterCharacter) {
            [self.locatorDelegate chipLocatorPanelDidConfirm:self];
            return;
        }
    }
    [super keyDown:event];
}

@end
