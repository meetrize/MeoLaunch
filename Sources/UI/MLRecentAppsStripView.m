#import "MLRecentAppsStripView.h"

#import "MLIconCache.h"
#import "MLStrings.h"

static const CGFloat kRecentIconSize = 52.0;
static const CGFloat kRecentMinGap = 12.0;
static const CGFloat kRecentLabelH = 14.0;
static const CGFloat kRecentTopPad = 6.0;
static const CGFloat kRecentBottomPad = 8.0;
static const CGFloat kRecentSidePad = 28.0;
/** Hard ceiling so ultra-wide screens don't grow unbounded. */
static const NSUInteger kRecentMaxCapacity = 40;

@interface MLRecentAppsStripView ()
@property (nonatomic, assign) NSInteger hoverIndex;
@property (nonatomic, assign) NSInteger menuPathIndex;
@property (nonatomic, copy) NSString *menuPath;
@end

@implementation MLRecentAppsStripView

+ (CGFloat)preferredHeight {
    return kRecentTopPad + kRecentIconSize + 4.0 + kRecentLabelH + kRecentBottomPad;
}

+ (NSUInteger)maxCountForWidth:(CGFloat)width {
    CGFloat usable = width - kRecentSidePad * 2.0;
    if (usable < kRecentIconSize) {
        return 1;
    }
    /* n * icon + (n-1) * minGap <= usable  →  n <= (usable + minGap) / (icon + minGap) */
    NSInteger n = (NSInteger)floor((usable + kRecentMinGap) / (kRecentIconSize + kRecentMinGap));
    if (n < 1) {
        n = 1;
    }
    if ((NSUInteger)n > kRecentMaxCapacity) {
        n = (NSInteger)kRecentMaxCapacity;
    }
    return (NSUInteger)n;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _hoverIndex = -1;
        _menuPathIndex = -1;
        self.wantsLayer = NO;
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setPaths:(NSArray<NSString *> *)paths {
    _paths = [paths copy] ?: @[];
    self.hoverIndex = -1;
    [self setNeedsDisplay:YES];
}

- (void)reloadData {
    [self setNeedsDisplay:YES];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self setNeedsDisplay:YES];
}

/**
 * Spread icons across the full usable width (side pads).
 * One icon stays centered; 2+ use equal gaps so the row fills the strip.
 */
- (NSRect)iconRectAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= self.paths.count) {
        return NSZeroRect;
    }
    NSUInteger count = self.paths.count;
    CGFloat usable = NSWidth(self.bounds) - kRecentSidePad * 2.0;
    if (usable < kRecentIconSize) {
        usable = kRecentIconSize;
    }
    CGFloat x;
    if (count <= 1) {
        x = kRecentSidePad + (usable - kRecentIconSize) * 0.5;
    } else {
        CGFloat gap = (usable - (CGFloat)count * kRecentIconSize) / (CGFloat)(count - 1);
        if (gap < kRecentMinGap) {
            gap = kRecentMinGap;
        }
        x = kRecentSidePad + (CGFloat)index * (kRecentIconSize + gap);
    }
    return NSMakeRect(x, kRecentTopPad, kRecentIconSize, kRecentIconSize);
}

- (NSImage *)iconImageAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= self.paths.count) {
        return nil;
    }
    NSString *path = self.paths[(NSUInteger)index];
    NSImage *cached = [self.iconCache cachedIconForPath:path];
    if (cached) {
        return cached;
    }
    return [self.iconCache slimIconForPath:path pointSize:kRecentIconSize];
}

- (NSInteger)indexAtPoint:(NSPoint)p {
    for (NSUInteger i = 0; i < self.paths.count; i++) {
        NSRect icon = [self iconRectAtIndex:(NSInteger)i];
        NSRect hit = NSInsetRect(icon, -6.0, -4.0);
        hit.size.height += kRecentLabelH + 6.0;
        if (NSPointInRect(p, hit)) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (NSString *)displayNameForPath:(NSString *)path {
    if (path.length == 0) {
        return @"";
    }
    NSString *name = [[NSFileManager defaultManager] displayNameAtPath:path];
    if (name.length == 0) {
        name = path.lastPathComponent.stringByDeletingPathExtension;
    }
    return name ?: @"";
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.paths.count == 0) {
        return;
    }

    NSRect bounds = self.bounds;

    /* Soft pill spanning the rail — full-width feel without hard edges. */
    NSRect pill = NSMakeRect(kRecentSidePad - 10.0,
                             2.0,
                             NSWidth(bounds) - (kRecentSidePad - 10.0) * 2.0,
                             NSHeight(bounds) - 4.0);
    if (NSWidth(pill) > 0 && NSHeight(pill) > 0) {
        NSBezierPath *pillPath = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:14.0 yRadius:14.0];
        [[NSColor colorWithCalibratedWhite:1.0 alpha:0.08] setFill];
        [pillPath fill];
    }

    NSDictionary *nameAttrs = @{
        NSFontAttributeName : [NSFont systemFontOfSize:10 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName : [NSColor colorWithCalibratedWhite:1.0 alpha:0.78],
    };

    NSUInteger count = self.paths.count;
    CGFloat nameMaxW = kRecentIconSize + kRecentMinGap;
    if (count >= 2) {
        CGFloat usable = NSWidth(bounds) - kRecentSidePad * 2.0;
        CGFloat gap = (usable - (CGFloat)count * kRecentIconSize) / (CGFloat)(count - 1);
        if (gap > kRecentMinGap) {
            nameMaxW = kRecentIconSize + gap - 4.0;
        }
    }

    for (NSUInteger i = 0; i < count; i++) {
        NSString *path = self.paths[i];
        NSRect iconRect = [self iconRectAtIndex:(NSInteger)i];
        BOOL hover = ((NSInteger)i == self.hoverIndex);

        if (hover) {
            NSRect glow = NSInsetRect(iconRect, -4.0, -4.0);
            NSBezierPath *g = [NSBezierPath bezierPathWithRoundedRect:glow xRadius:10.0 yRadius:10.0];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.12] setFill];
            [g fill];
        }

        NSImage *icon = [self.iconCache cachedIconForPath:path];
        if (!icon) {
            __weak typeof(self) weakSelf = self;
            [self.iconCache loadIconForPath:path onLoaded:^(NSString *loadedPath, NSImage *image) {
                (void)loadedPath;
                (void)image;
                [weakSelf setNeedsDisplay:YES];
            }];
        }
        if (icon) {
            [icon drawInRect:iconRect
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:1.0
              respectFlipped:YES
                       hints:@{NSImageHintInterpolation : @(NSImageInterpolationHigh)}];
        }

        NSString *name = [self displayNameForPath:path];
        NSSize textSize = [name sizeWithAttributes:nameAttrs];
        NSString *drawName = name;
        if (textSize.width > nameMaxW) {
            while (drawName.length > 1) {
                drawName = [drawName substringToIndex:drawName.length - 1];
                NSString *trial = [drawName stringByAppendingString:@"…"];
                if ([trial sizeWithAttributes:nameAttrs].width <= nameMaxW) {
                    drawName = trial;
                    textSize = [drawName sizeWithAttributes:nameAttrs];
                    break;
                }
            }
        }
        NSPoint tp = NSMakePoint(NSMidX(iconRect) - textSize.width * 0.5,
                                 NSMaxY(iconRect) + 3.0);
        [drawName drawAtPoint:tp withAttributes:nameAttrs];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) {
        [self removeTrackingArea:area];
    }
    NSTrackingAreaOptions opts = NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                                 NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:opts
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    if (idx != self.hoverIndex) {
        self.hoverIndex = idx;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.hoverIndex >= 0) {
        self.hoverIndex = -1;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    if (idx < 0 || (NSUInteger)idx >= self.paths.count) {
        [self.delegate recentAppsStripDidClickBackground:self];
        return;
    }
    NSString *path = self.paths[(NSUInteger)idx];
    [self.delegate recentAppsStrip:self didActivatePath:path];
}

- (NSMenuItem *)menuItemWithTitle:(NSString *)title
                           action:(MLOverlayIconMenuAction)action
                          enabled:(BOOL)enabled {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(contextMenuAction:)
                                           keyEquivalent:@""];
    item.target = self;
    item.tag = (NSInteger)action;
    item.enabled = enabled;
    return item;
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    if (idx < 0 || (NSUInteger)idx >= self.paths.count) {
        return;
    }
    NSString *path = self.paths[(NSUInteger)idx];
    MLOverlayIconMenuFlags *flags = [[MLOverlayIconMenuFlags alloc] init];
    flags.isApp = YES;
    flags.appPath = path.stringByStandardizingPath;
    flags.canPin = YES;
    [self.delegate recentAppsStrip:self iconMenuFlags:flags forPath:flags.appPath];
    if (!flags.isApp || flags.appPath.length == 0) {
        return;
    }

    self.menuPathIndex = idx;
    self.menuPath = flags.appPath;
    self.hoverIndex = idx;
    [self setNeedsDisplay:YES];

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"RecentApp"];
    [menu addItem:[self menuItemWithTitle:[MLStrings t:@"overlay.menu.open"]
                                   action:MLOverlayIconMenuActionOpen
                                  enabled:YES]];
    [menu addItem:[self menuItemWithTitle:[MLStrings t:@"overlay.menu.reveal_in_finder"]
                                   action:MLOverlayIconMenuActionRevealInFinder
                                  enabled:YES]];
    [menu addItem:[NSMenuItem separatorItem]];

    NSString *pinTitle = flags.pinned ? [MLStrings t:@"overlay.menu.unpin"]
                                      : [MLStrings t:@"overlay.menu.pin"];
    [menu addItem:[self menuItemWithTitle:pinTitle
                                   action:MLOverlayIconMenuActionPinToggle
                                  enabled:flags.canPin]];

    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *moveRoot = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"overlay.menu.move_to"]
                                                      action:nil
                                               keyEquivalent:@""];
    NSArray<NSString *> *folderIds = flags.folderIds ?: @[];
    NSArray<NSString *> *folderNames = flags.folderNames ?: @[];
    if (folderIds.count == 0) {
        moveRoot.enabled = NO;
        NSMenu *emptySub = [[NSMenu alloc] initWithTitle:[MLStrings t:@"overlay.menu.move_to"]];
        [emptySub addItem:[self menuItemWithTitle:[MLStrings t:@"overlay.menu.no_folders"]
                                           action:MLOverlayIconMenuActionMoveToFolder
                                          enabled:NO]];
        moveRoot.submenu = emptySub;
    } else {
        NSMenu *sub = [[NSMenu alloc] initWithTitle:[MLStrings t:@"overlay.menu.move_to"]];
        NSUInteger n = MIN(folderIds.count, folderNames.count);
        for (NSUInteger i = 0; i < n; i++) {
            NSString *fid = folderIds[i];
            NSString *fname = folderNames[i];
            if (fid.length == 0) {
                continue;
            }
            if (fname.length == 0) {
                fname = [MLStrings t:@"overlay.menu.folder_default"];
            }
            NSMenuItem *item = [self menuItemWithTitle:fname
                                                action:MLOverlayIconMenuActionMoveToFolder
                                               enabled:YES];
            item.representedObject = fid;
            [sub addItem:item];
        }
        moveRoot.submenu = sub;
        moveRoot.enabled = (sub.numberOfItems > 0);
    }
    [menu addItem:moveRoot];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:[self menuItemWithTitle:[MLStrings t:@"overlay.menu.uninstall"]
                                   action:MLOverlayIconMenuActionUninstall
                                  enabled:flags.canUninstall]];

    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (void)contextMenuAction:(NSMenuItem *)sender {
    MLOverlayIconMenuAction action = (MLOverlayIconMenuAction)sender.tag;
    NSString *path = self.menuPath;
    self.menuPath = nil;
    self.menuPathIndex = -1;
    NSString *folderId = nil;
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        folderId = (NSString *)sender.representedObject;
    }
    if (path.length == 0) {
        return;
    }
    [self.delegate recentAppsStrip:self
            didSelectIconMenuAction:action
                            forPath:path
                           folderId:folderId];
}

@end
