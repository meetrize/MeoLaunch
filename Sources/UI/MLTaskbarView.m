#import "MLTaskbarView.h"

#import "MLHotKeyDisplay.h"
#import "MLIconCache.h"
#import "MLStrings.h"
#import "MLTaskbarCornerIconStore.h"

#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>

@implementation MLTaskbarItem
@end

@implementation MLTaskbarMenuFlags
@end

@interface MLTaskbarView ()
@property (nonatomic, assign) NSInteger menuIndex;
@property (nonatomic, assign) BOOL dragTracking;
@property (nonatomic, assign, readwrite) BOOL dragActive;
@property (nonatomic, assign) NSInteger dragSourceIndex;
@property (nonatomic, assign) NSPoint dragStartPoint;
@property (nonatomic, assign) NSPoint dragOffsetInCell;
@property (nonatomic, assign) NSInteger dropInsertIndex;
@property (nonatomic, assign) NSInteger gapAnimFromDest;
@property (nonatomic, assign) NSTimeInterval gapAnimStart;
@property (nonatomic, assign) MLTaskbarChipZone localDragZone;
@property (nonatomic, assign) BOOL externalPreviewActive;
@property (nonatomic, assign) MLTaskbarChipZone externalPreviewZone;
@property (nonatomic, assign) NSInteger externalInsertIndex;
@property (nonatomic, assign) CGFloat externalPlaceholderWidth;
@property (nonatomic, strong) NSWindow *ghostWindow;
@property (nonatomic, strong) NSImageView *ghostImageView;
@property (nonatomic, assign) NSInteger pendingAudioBadgeIndex;
@property (nonatomic, assign) BOOL pendingSearchButtonClick;
@property (nonatomic, assign) NSInteger pendingCornerIconIndex;
@property (nonatomic, strong) NSTimer *busyAnimationTimer;
@property (nonatomic, assign) CGFloat busyAnimationPhase;
/** 0…1 pulse for attention ring (success/error flash). */
@property (nonatomic, assign) CGFloat attentionPulsePhase;
/** External file/dir drag highlight (-1 = none). */
@property (nonatomic, assign) NSInteger fileDropHighlightIndex;
/**
 * Last successfully painted icons by path. Survives icon-cache purge / soft
 * reload so drawRect never flashes gray placeholders while new bitmaps load.
 */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *paintedIcons;
/** Visual fingerprint of current items — skip full redraw when unchanged. */
@property (nonatomic, copy) NSString *itemsVisualSignature;
@end

@implementation MLTaskbarView

/*
 * Light "mist" taskbar palette
 *   bar fill:     #E8ECF2 @ 0.94
 *   chip idle:    #FFFFFF @ 0.96 + stroke #C9D0DB
 *   chip min:     #F1F3F7 + stroke #D3D8E2
 *   chip active:  #D8E6FA + stroke #4F7FE8
 *   pinned only:  bare full-color icon (no chip / no title), left-packed
 *   title:        #1F2937 / active #14305C
 */

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _iconSize = 32.0;
        _spacing = 2.0;
        _barHeight = 40.0;
        _itemMaxWidth = 160.0;
        _itemMinWidth = 72.0;
        _items = @[];
        _menuIndex = -1;
        _dragSourceIndex = -1;
        _dropInsertIndex = -1;
        _pendingAudioBadgeIndex = -1;
        _pendingSearchButtonClick = NO;
        _pendingCornerIconIndex = -1;
        _showsSearchButton = YES;
        _cornerIcons = @[];
        _allCornerIcons = @[];
        _gapAnimFromDest = -1;
        _localDragZone = MLTaskbarChipZoneNone;
        _externalPreviewZone = MLTaskbarChipZoneNone;
        _externalInsertIndex = -1;
        _fileDropHighlightIndex = -1;
        _paintedIcons = [NSMutableDictionary dictionary];
        _itemsVisualSignature = @"";
        self.wantsLayer = YES;
        /* Manual wantsLayer defaults can skip drawRect on setNeedsDisplay. */
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        /* Accept Finder / file-manager drops onto chips (activate target app). */
        [self registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_busyAnimationTimer invalidate];
    [self destroyGhostWindow];
}

- (BOOL)isFlipped {
    return YES;
}

- (NSString *)ml_visualSignatureForItems:(NSArray<MLTaskbarItem *> *)items {
    if (items.count == 0) {
        return @"";
    }
    NSMutableString *sig = [NSMutableString stringWithCapacity:items.count * 48];
    for (MLTaskbarItem *it in items) {
        [sig appendFormat:@"%@\x1f%u\x1f%@\x1f%ld\x1f%d%d%d%d%ld%ld\x1e",
         it.path ?: @"",
         (unsigned)it.windowID,
         it.title ?: @"",
         (long)it.kind,
         it.pinned ? 1 : 0,
         it.minimized ? 1 : 0,
         it.active ? 1 : 0,
         it.busy ? 1 : 0,
         (long)it.audioState,
         (long)it.attention];
    }
    return sig;
}

/** Cache hit, else last painted bitmap for this path (never blank mid-refresh). */
- (NSImage *)ml_displayIconForPath:(NSString *)path {
    if (path.length == 0) {
        return nil;
    }
    NSImage *icon = [self.iconCache cachedIconForPath:path];
    if (icon) {
        self.paintedIcons[path] = icon;
        NSString *std = path.stringByStandardizingPath;
        if (std.length > 0 && ![std isEqualToString:path]) {
            self.paintedIcons[std] = icon;
        }
        return icon;
    }
    icon = self.paintedIcons[path];
    if (icon) {
        return icon;
    }
    NSString *std = path.stringByStandardizingPath;
    if (std.length > 0) {
        return self.paintedIcons[std];
    }
    return nil;
}

- (void)ml_rememberPaintedIcon:(NSImage *)image forPath:(NSString *)path {
    if (!image || path.length == 0) {
        return;
    }
    self.paintedIcons[path] = image;
    NSString *std = path.stringByStandardizingPath;
    if (std.length > 0 && ![std isEqualToString:path]) {
        self.paintedIcons[std] = image;
    }
}

- (void)ml_prunePaintedIconsToCurrentItems {
    if (self.paintedIcons.count == 0) {
        return;
    }
    NSMutableSet<NSString *> *live = [NSMutableSet set];
    for (MLTaskbarItem *item in self.items) {
        if (item.path.length == 0) {
            continue;
        }
        [live addObject:item.path];
        NSString *std = item.path.stringByStandardizingPath;
        if (std.length > 0) {
            [live addObject:std];
        }
    }
    for (MLTaskbarCornerIcon *icon in self.cornerIcons) {
        if (icon.appPath.length == 0) {
            continue;
        }
        [live addObject:icon.appPath];
        NSString *std = icon.appPath.stringByStandardizingPath;
        if (std.length > 0) {
            [live addObject:std];
        }
    }
    NSArray<NSString *> *keys = self.paintedIcons.allKeys;
    for (NSString *key in keys) {
        if (![live containsObject:key]) {
            [self.paintedIcons removeObjectForKey:key];
        }
    }
}

- (void)prefetchIconsForCornerIcons {
    if (!self.iconCache) {
        return;
    }
    for (MLTaskbarCornerIcon *icon in self.cornerIcons) {
        if (icon.appPath.length == 0) {
            continue;
        }
        NSImage *cached = [self.iconCache cachedIconForPath:icon.appPath];
        if (cached) {
            [self ml_rememberPaintedIcon:cached forPath:icon.appPath];
            continue;
        }
        __weak typeof(self) weakSelf = self;
        NSString *path = icon.appPath;
        [self.iconCache loadIconForPath:path
                               onLoaded:^(NSString *loadedPath, NSImage *image) {
                                   __strong typeof(weakSelf) self = weakSelf;
                                   if (!self || !image) {
                                       return;
                                   }
                                   [self ml_rememberPaintedIcon:image forPath:loadedPath];
                                   [self setNeedsDisplay:YES];
                               }];
    }
}

- (void)prefetchIconsForCurrentItems {
    if (!self.iconCache) {
        return;
    }
    for (MLTaskbarItem *item in self.items) {
        if (item.path.length == 0) {
            continue;
        }
        NSImage *cached = [self.iconCache cachedIconForPath:item.path];
        if (cached) {
            [self ml_rememberPaintedIcon:cached forPath:item.path];
            continue;
        }
        __weak typeof(self) weakSelf = self;
        NSString *path = item.path;
        [self.iconCache loadIconForPath:path
                               onLoaded:^(NSString *loadedPath, NSImage *image) {
                                   __strong typeof(weakSelf) self = weakSelf;
                                   if (!self || !image) {
                                       return;
                                   }
                                   [self ml_rememberPaintedIcon:image forPath:loadedPath];
                                   for (MLTaskbarItem *it in self.items) {
                                       if ([it.path isEqualToString:loadedPath] ||
                                           [it.path.stringByStandardizingPath
                                               isEqualToString:loadedPath.stringByStandardizingPath]) {
                                           /* Do not clear layer.contents — swap in place. */
                                           [self setNeedsDisplay:YES];
                                           break;
                                       }
                                   }
                               }];
    }
}

- (void)setItems:(NSArray<MLTaskbarItem *> *)items {
    NSArray<MLTaskbarItem *> *next = [items copy] ?: @[];
    NSString *sig = [self ml_visualSignatureForItems:next];
    BOOL sameVisual = [sig isEqualToString:self.itemsVisualSignature];
    _items = next;
    self.itemsVisualSignature = sig;
    [self syncBusyAnimation];
    [self ml_prunePaintedIconsToCurrentItems];
    if (!sameVisual) {
        /* Keep prior layer bitmap until drawRect finishes — no contents=nil. */
        [self setNeedsDisplay:YES];
    }
    [self prefetchIconsForCurrentItems];
}

- (void)refreshBusyAnimation {
    [self syncBusyAnimation];
    [self setNeedsDisplay:YES];
}

- (BOOL)hasBusyItems {
    for (MLTaskbarItem *item in self.items) {
        if (item.busy) {
            return YES;
        }
    }
    return NO;
}

- (void)expireAttentionIfNeeded {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    for (MLTaskbarItem *item in self.items) {
        if (item.attention == MLTaskbarAttentionNone) {
            continue;
        }
        if (item.attentionUntil > 0 && now >= item.attentionUntil) {
            item.attention = MLTaskbarAttentionNone;
            item.attentionUntil = 0;
        }
    }
}

- (BOOL)hasAttentionItems {
    [self expireAttentionIfNeeded];
    for (MLTaskbarItem *item in self.items) {
        if (!item.busy && item.attention != MLTaskbarAttentionNone) {
            return YES;
        }
    }
    return NO;
}

- (void)syncBusyAnimation {
    BOOL needTimer = [self hasBusyItems] || [self hasAttentionItems];
    if (needTimer) {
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
                                         if (!self) {
                                             return;
                                         }
                                         if ([self hasBusyItems]) {
                                             self.busyAnimationPhase =
                                                 fmod(self.busyAnimationPhase + 24.0, 360.0);
                                         }
                                         if ([self hasAttentionItems]) {
                                             self.attentionPulsePhase =
                                                 fmod(self.attentionPulsePhase + 0.14, 1.0);
                                         } else {
                                             self.attentionPulsePhase = 0;
                                         }
                                         if (![self hasBusyItems] && ![self hasAttentionItems]) {
                                             [self.busyAnimationTimer invalidate];
                                             self.busyAnimationTimer = nil;
                                             self.busyAnimationPhase = 0;
                                             self.attentionPulsePhase = 0;
                                             return;
                                         }
                                         [self setNeedsDisplay:YES];
                                     }];
        [[NSRunLoop mainRunLoop] addTimer:self.busyAnimationTimer
                                  forMode:NSRunLoopCommonModes];
    } else {
        [self.busyAnimationTimer invalidate];
        self.busyAnimationTimer = nil;
        self.busyAnimationPhase = 0;
        self.attentionPulsePhase = 0;
    }
}

- (void)reloadIconsFromApps {
    /*
     * Soft refresh: keep showing painted / cached icons while new slim
     * bitmaps load, then a single setNeedsDisplay. Never clear layer.contents
     * (that blanked the whole bar for a frame).
     */
    NSArray<MLTaskbarItem *> *items = [self.items copy];
    MLIconCache *cache = self.iconCache;
    if (!cache || items.count == 0) {
        return;
    }
    NSMutableSet<NSString *> *paths = [NSMutableSet set];
    for (MLTaskbarItem *item in items) {
        if (item.path.length > 0) {
            [paths addObject:item.path];
        }
    }
    if (paths.count == 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    __block NSUInteger remaining = paths.count;
    void (^oneDone)(NSString *, NSImage *) = ^(NSString *loadedPath, NSImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        if (image) {
            [self ml_rememberPaintedIcon:image forPath:loadedPath];
        }
        if (remaining > 0) {
            remaining -= 1;
        }
        if (remaining == 0) {
            [self setNeedsDisplay:YES];
        }
    };
    for (NSString *path in paths) {
        [cache reloadIconForPath:path onLoaded:oneDone];
    }
}

- (CGFloat)edgeInset {
    return 3.0;
}

/** Bare icon slot for pinned-not-running launchers. */
- (CGFloat)pinnedSlotWidth {
    return self.iconSize + 4.0;
}

- (CGFloat)searchButtonSlotWidth {
    return self.iconSize + 4.0;
}

- (CGFloat)cornerIconSlotWidth {
    return self.iconSize + 4.0;
}

- (CGFloat)leadingChromeWidth {
    if (!self.showsSearchButton) {
        return 0;
    }
    return [self searchButtonSlotWidth] + self.spacing;
}

- (CGFloat)trailingChromeWidth {
    NSUInteger n = self.cornerIcons.count;
    if (n == 0) {
        return 0;
    }
    /* Icon strip + one spacing gap before chips (matches former Show Desktop reserve). */
    return (CGFloat)n * [self cornerIconSlotWidth] + (CGFloat)n * self.spacing;
}

- (CGFloat)chipsOriginX {
    return [self edgeInset] + [self leadingChromeWidth];
}

- (void)setShowsSearchButton:(BOOL)showsSearchButton {
    if (_showsSearchButton == showsSearchButton) {
        return;
    }
    _showsSearchButton = showsSearchButton;
    [self setNeedsDisplay:YES];
}

- (void)setCornerIcons:(NSArray<MLTaskbarCornerIcon *> *)cornerIcons {
    _cornerIcons = [cornerIcons copy] ?: @[];
    [self refreshCornerIconToolTips];
    [self prefetchIconsForCornerIcons];
    [self setNeedsDisplay:YES];
}

- (void)setAllCornerIcons:(NSArray<MLTaskbarCornerIcon *> *)allCornerIcons {
    _allCornerIcons = [allCornerIcons copy] ?: @[];
}

- (void)refreshCornerIconToolTips {
    [self removeAllToolTips];
    for (NSInteger i = 0; i < (NSInteger)self.cornerIcons.count; i++) {
        NSRect r = [self cornerIconRectAtIndex:i];
        if (!NSIsEmptyRect(r)) {
            [self addToolTipRect:r owner:self userData:NULL];
        }
    }
}

- (NSString *)view:(NSView *)view
    stringForToolTip:(NSToolTipTag)tag
               point:(NSPoint)point
            userData:(void *)data {
    (void)view;
    (void)tag;
    (void)data;
    NSInteger idx = [self cornerIconIndexAtPoint:point];
    if (idx < 0 || idx >= (NSInteger)self.cornerIcons.count) {
        return nil;
    }
    MLTaskbarCornerIcon *icon = self.cornerIcons[(NSUInteger)idx];
    NSString *keys = [MLHotKeyDisplay displayStringForKeyCode:icon.keyCode
                                                      command:icon.command
                                                       option:icon.option
                                                      control:icon.control
                                                        shift:icon.shift];
    NSString *name = [icon displayName];
    if (keys.length > 0) {
        return [NSString stringWithFormat:@"%@ (%@)", name, keys];
    }
    return name;
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self refreshCornerIconToolTips];
}

- (NSRect)searchButtonRect {
    if (!self.showsSearchButton) {
        return NSZeroRect;
    }
    CGFloat y = (NSHeight(self.bounds) - self.barHeight) * 0.5;
    if (y < 0) {
        y = 0;
    }
    return NSMakeRect([self edgeInset], y, [self searchButtonSlotWidth], self.barHeight);
}

- (NSRect)cornerIconRectAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.cornerIcons.count) {
        return NSZeroRect;
    }
    CGFloat y = (NSHeight(self.bounds) - self.barHeight) * 0.5;
    if (y < 0) {
        y = 0;
    }
    CGFloat slot = [self cornerIconSlotWidth];
    CGFloat gap = self.spacing;
    NSUInteger n = self.cornerIcons.count;
    /* Left→right order; last icon flush to right edgeInset. */
    CGFloat total = (CGFloat)n * slot + (CGFloat)(n > 0 ? (n - 1) : 0) * gap;
    CGFloat startX = NSWidth(self.bounds) - [self edgeInset] - total;
    CGFloat x = startX + (CGFloat)index * (slot + gap);
    return NSMakeRect(x, y, slot, self.barHeight);
}

- (NSInteger)cornerIconIndexAtPoint:(NSPoint)p {
    for (NSInteger i = 0; i < (NSInteger)self.cornerIcons.count; i++) {
        NSRect r = [self cornerIconRectAtIndex:i];
        if (!NSIsEmptyRect(r) && NSPointInRect(p, r)) {
            return i;
        }
    }
    return -1;
}

- (BOOL)isPinnedIconOnly:(MLTaskbarItem *)item {
    return item && item.kind == MLTaskbarItemPinnedOnly;
}

- (NSInteger)pinZoneCount {
    NSInteger n = 0;
    for (MLTaskbarItem *item in self.items) {
        if (![self isPinnedIconOnly:item]) {
            break;
        }
        n++;
    }
    return n;
}

- (MLTaskbarChipZone)zoneForIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return MLTaskbarChipZoneNone;
    }
    if ([self isPinnedIconOnly:self.items[(NSUInteger)index]]) {
        return MLTaskbarChipZonePin;
    }
    return MLTaskbarChipZoneWindow;
}

- (NSInteger)zoneStartIndex:(MLTaskbarChipZone)zone {
    if (zone == MLTaskbarChipZonePin) {
        return 0;
    }
    if (zone == MLTaskbarChipZoneWindow) {
        return [self pinZoneCount];
    }
    return 0;
}

- (NSInteger)zoneCount:(MLTaskbarChipZone)zone {
    NSInteger pins = [self pinZoneCount];
    if (zone == MLTaskbarChipZonePin) {
        return pins;
    }
    if (zone == MLTaskbarChipZoneWindow) {
        return (NSInteger)self.items.count - pins;
    }
    return 0;
}

- (CGFloat)windowChipWidth {
    NSUInteger pinnedN = 0;
    NSUInteger windowN = 0;
    for (MLTaskbarItem *item in self.items) {
        if ([self isPinnedIconOnly:item]) {
            pinnedN++;
        } else {
            windowN++;
        }
    }
    if (windowN == 0) {
        return self.itemMaxWidth;
    }
    CGFloat inset = [self edgeInset];
    CGFloat avail = NSWidth(self.bounds) - inset * 2.0 - [self leadingChromeWidth] -
                    [self trailingChromeWidth];
    CGFloat spacing = self.spacing;
    CGFloat pinnedW = [self pinnedSlotWidth];
    CGFloat pinnedSpan = pinnedN * pinnedW + (pinnedN > 0 ? (pinnedN - 1) * spacing : 0);
    if (pinnedN > 0 && windowN > 0) {
        pinnedSpan += spacing;
    }
    CGFloat remain = avail - pinnedSpan;
    if (remain < 0) {
        remain = 0;
    }
    CGFloat maxW = self.itemMaxWidth;
    CGFloat minW = self.itemMinWidth;
    CGFloat need = windowN * maxW + (windowN > 1 ? (windowN - 1) * spacing : 0);
    if (need <= remain) {
        return maxW;
    }
    CGFloat w = (remain - (windowN > 1 ? (windowN - 1) * spacing : 0)) / (CGFloat)windowN;
    if (w < minW) {
        w = minW;
    }
    if (w > maxW) {
        w = maxW;
    }
    return w;
}

- (CGFloat)widthForItem:(MLTaskbarItem *)item chipWidth:(CGFloat)chipW {
    if ([self isPinnedIconOnly:item]) {
        return [self pinnedSlotWidth];
    }
    return chipW;
}

- (CGFloat)widthForItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return 0;
    }
    return [self widthForItem:self.items[(NSUInteger)index] chipWidth:[self windowChipWidth]];
}

- (NSRect)rectForItemAtIndex:(NSInteger)index chipWidth:(CGFloat)chipW {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return NSZeroRect;
    }
    CGFloat x = [self chipsOriginX];
    for (NSInteger i = 0; i < index; i++) {
        MLTaskbarItem *prev = self.items[(NSUInteger)i];
        x += [self widthForItem:prev chipWidth:chipW] + self.spacing;
    }
    CGFloat w = [self widthForItem:self.items[(NSUInteger)index] chipWidth:chipW];
    CGFloat y = (NSHeight(self.bounds) - self.barHeight) * 0.5;
    if (y < 0) {
        y = 0;
    }
    return NSMakeRect(x, y, w, self.barHeight);
}

- (NSInteger)indexAtPoint:(NSPoint)p {
    CGFloat chipW = [self windowChipWidth];
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSRect r = [self rectForItemAtIndex:i chipWidth:chipW];
        if (NSPointInRect(p, r)) {
            return i;
        }
    }
    return -1;
}

- (NSRect)iconRectForItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return NSZeroRect;
    }
    MLTaskbarItem *item = self.items[(NSUInteger)index];
    if ([self isPinnedIconOnly:item]) {
        return NSZeroRect;
    }
    CGFloat chipW = [self windowChipWidth];
    NSRect cell = [self layoutRectForIndex:index chipWidth:chipW];
    if (NSIsEmptyRect(cell)) {
        return NSZeroRect;
    }
    NSRect chip = NSInsetRect(cell, 0.0, 3.0);
    return NSMakeRect(NSMinX(chip) + 6.0,
                      NSMinY(chip) + (NSHeight(chip) - self.iconSize) * 0.5,
                      self.iconSize,
                      self.iconSize);
}

- (NSRect)audioBadgeRectForItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return NSZeroRect;
    }
    MLTaskbarItem *item = self.items[(NSUInteger)index];
    if (item.audioState == MLTaskbarAudioNone) {
        return NSZeroRect;
    }
    NSRect iconRect = [self iconRectForItemAtIndex:index];
    if (NSIsEmptyRect(iconRect)) {
        return NSZeroRect;
    }
    CGFloat s = 16.0; /* hit slightly larger than draw */
    return NSMakeRect(NSMaxX(iconRect) - s + 3.0,
                      NSMaxY(iconRect) - s + 2.0,
                      s,
                      s);
}

- (NSRect)rectForItemAtIndex:(NSInteger)index {
    return [self rectForItemAtIndex:index chipWidth:[self windowChipWidth]];
}

- (NSInteger)destinationIndexAtPoint:(NSPoint)p
                              inZone:(MLTaskbarChipZone)zone
                        sourceIndex:(NSInteger)sourceIndex {
    NSInteger start = [self zoneStartIndex:zone];
    NSInteger count = [self zoneCount:zone];
    if (count <= 0 || zone == MLTaskbarChipZoneNone) {
        return -1;
    }
    if (sourceIndex < start || sourceIndex >= start + count) {
        return -1;
    }

    CGFloat chipW = [self windowChipWidth];
    NSInteger hit = -1;
    for (NSInteger i = 0; i < count; i++) {
        NSInteger abs = start + i;
        NSRect r = [self rectForItemAtIndex:abs chipWidth:chipW];
        if (p.x < NSMaxX(r)) {
            hit = abs;
            break;
        }
    }
    NSInteger insertAt;
    if (hit < 0) {
        insertAt = start + count;
    } else {
        NSRect icon = [self rectForItemAtIndex:hit chipWidth:chipW];
        insertAt = hit;
        if (!NSIsEmptyRect(icon) && p.x > NSMidX(icon)) {
            insertAt = hit + 1;
        }
    }
    if (insertAt > start + count) {
        insertAt = start + count;
    }

    NSInteger dest = insertAt;
    if (sourceIndex < insertAt) {
        dest = insertAt - 1;
    }
    if (dest < start) {
        dest = start;
    }
    if (dest >= start + count) {
        dest = start + count - 1;
    }
    return dest;
}

- (NSInteger)externalInsertIndexAtPoint:(NSPoint)p inZone:(MLTaskbarChipZone)zone {
    NSInteger start = [self zoneStartIndex:zone];
    NSInteger count = [self zoneCount:zone];
    if (zone == MLTaskbarChipZoneNone) {
        return -1;
    }
    /* Empty zone: still allow drop at start. */
    if (count == 0) {
        CGFloat chipW = [self windowChipWidth];
        CGFloat x = [self chipsOriginX];
        for (NSInteger i = 0; i < start; i++) {
            x += [self widthForItem:self.items[(NSUInteger)i] chipWidth:chipW] + self.spacing;
        }
        /* Anywhere on the bar maps to the empty zone insert. */
        (void)x;
        return start;
    }

    CGFloat chipW = [self windowChipWidth];
    NSInteger hit = -1;
    for (NSInteger i = 0; i < count; i++) {
        NSInteger abs = start + i;
        NSRect r = [self rectForItemAtIndex:abs chipWidth:chipW];
        if (p.x < NSMaxX(r)) {
            hit = abs;
            break;
        }
    }
    if (hit < 0) {
        return start + count;
    }
    NSRect icon = [self rectForItemAtIndex:hit chipWidth:chipW];
    if (!NSIsEmptyRect(icon) && p.x > NSMidX(icon)) {
        return hit + 1;
    }
    return hit;
}

- (NSInteger)shiftedIndex:(NSInteger)index source:(NSInteger)src dest:(NSInteger)dest {
    if (index == src) {
        return -1;
    }
    if (src < 0 || dest < 0 || src == dest) {
        return index;
    }
    if (src < dest) {
        if (index > src && index <= dest) {
            return index - 1;
        }
    } else if (dest < src) {
        if (index >= dest && index < src) {
            return index + 1;
        }
    }
    return index;
}

- (BOOL)reorderGapActive {
    return self.dragActive && self.dropInsertIndex >= 0 && self.dragSourceIndex >= 0 &&
           !self.externalPreviewActive;
}

- (BOOL)externalGapActive {
    return self.externalPreviewActive && self.externalInsertIndex >= 0 &&
           self.externalPreviewZone != MLTaskbarChipZoneNone;
}

- (CGFloat)gapAnimProgress {
    if (self.gapAnimStart <= 0) {
        return 1.0;
    }
    const NSTimeInterval dur = 0.14;
    CGFloat t = (CGFloat)((CACurrentMediaTime() - self.gapAnimStart) / dur);
    if (t >= 1.0) {
        return 1.0;
    }
    if (t <= 0.0) {
        return 0.0;
    }
    return 1.0 - (1.0 - t) * (1.0 - t);
}

- (void)gapAnimTick {
    [self setNeedsDisplay:YES];
    if ([self gapAnimProgress] < 1.0) {
        [self performSelector:@selector(gapAnimTick) withObject:nil afterDelay:1.0 / 60.0];
    }
}

- (void)setDropInsertIndexAnimated:(NSInteger)dest {
    if (dest == self.dropInsertIndex) {
        return;
    }
    if (self.dropInsertIndex >= 0) {
        self.gapAnimFromDest = self.dropInsertIndex;
    } else if (self.dragSourceIndex >= 0) {
        self.gapAnimFromDest = self.dragSourceIndex;
    } else {
        self.gapAnimFromDest = dest;
    }
    self.dropInsertIndex = dest;
    self.gapAnimStart = CACurrentMediaTime();
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(gapAnimTick) object:nil];
    [self setNeedsDisplay:YES];
    [self performSelector:@selector(gapAnimTick) withObject:nil afterDelay:1.0 / 60.0];
}

- (void)setLocalDragPreviewSourceIndex:(NSInteger)sourceIndex insertIndex:(NSInteger)insertIndex {
    self.externalPreviewActive = NO;
    self.externalInsertIndex = -1;
    self.dragSourceIndex = sourceIndex;
    self.localDragZone = [self zoneForIndex:sourceIndex];
    [self setDropInsertIndexAnimated:insertIndex];
}

- (void)setExternalDragPreviewInZone:(MLTaskbarChipZone)zone
                         insertIndex:(NSInteger)insertIndex
                    placeholderWidth:(CGFloat)width {
    BOOL same = self.externalPreviewActive && self.externalPreviewZone == zone &&
                self.externalInsertIndex == insertIndex;
    self.externalPreviewActive = YES;
    self.externalPreviewZone = zone;
    self.externalPlaceholderWidth = MAX(width, 8.0);
    if (self.dropInsertIndex >= 0 || self.dragActive) {
        self.dropInsertIndex = -1;
        self.dragSourceIndex = -1;
    }
    if (!same) {
        if (self.externalInsertIndex >= 0) {
            self.gapAnimFromDest = self.externalInsertIndex;
        } else {
            self.gapAnimFromDest = insertIndex;
        }
        self.externalInsertIndex = insertIndex;
        self.gapAnimStart = CACurrentMediaTime();
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(gapAnimTick) object:nil];
        [self performSelector:@selector(gapAnimTick) withObject:nil afterDelay:1.0 / 60.0];
    } else {
        self.externalInsertIndex = insertIndex;
    }
    [self setNeedsDisplay:YES];
}

- (void)clearDragPreview {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(gapAnimTick) object:nil];
    self.dropInsertIndex = -1;
    self.gapAnimFromDest = -1;
    self.gapAnimStart = 0;
    self.localDragZone = MLTaskbarChipZoneNone;
    self.externalPreviewActive = NO;
    self.externalPreviewZone = MLTaskbarChipZoneNone;
    self.externalInsertIndex = -1;
    self.externalPlaceholderWidth = 0;
    [self setNeedsDisplay:YES];
}

- (NSRect)layoutRectForIndex:(NSInteger)index chipWidth:(CGFloat)chipW {
    if ([self reorderGapActive] || [self externalGapActive]) {
        return [self visualRectForModelIndex:index chipWidth:chipW];
    }
    return [self rectForItemAtIndex:index chipWidth:chipW];
}

/**
 * Pack chips left-to-right. Local drag: leave a hole at `dest` (placeholder) and
 * omit the source chip (shown by the ghost). External drag: insert placeholder width.
 */
- (NSRect)visualRectForModelIndex:(NSInteger)modelIndex chipWidth:(CGFloat)chipW {
    CGFloat y = (NSHeight(self.bounds) - self.barHeight) * 0.5;
    if (y < 0) {
        y = 0;
    }

    if ([self reorderGapActive]) {
        NSInteger src = self.dragSourceIndex;
        NSInteger dest = self.dropInsertIndex;
        if (modelIndex == src || src < 0 || dest < 0) {
            return NSZeroRect;
        }
        CGFloat holeW = [self widthForItem:self.items[(NSUInteger)src] chipWidth:chipW];
        NSMutableArray<NSNumber *> *order = [NSMutableArray array];
        for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
            if (i == src) {
                continue;
            }
            [order addObject:@(i)];
        }
        [order sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            NSInteger va = [self shiftedIndex:a.integerValue source:src dest:dest];
            NSInteger vb = [self shiftedIndex:b.integerValue source:src dest:dest];
            if (va < vb) {
                return NSOrderedAscending;
            }
            if (va > vb) {
                return NSOrderedDescending;
            }
            return NSOrderedSame;
        }];

        CGFloat x = [self chipsOriginX];
        BOOL holePlaced = NO;
        for (NSNumber *num in order) {
            NSInteger mi = num.integerValue;
            NSInteger vis = [self shiftedIndex:mi source:src dest:dest];
            if (!holePlaced && vis >= dest) {
                x += holeW + self.spacing;
                holePlaced = YES;
            }
            CGFloat w = [self widthForItem:self.items[(NSUInteger)mi] chipWidth:chipW];
            if (mi == modelIndex) {
                return NSMakeRect(x, y, w, self.barHeight);
            }
            x += w + self.spacing;
        }
        return NSZeroRect;
    }

    if ([self externalGapActive]) {
        NSInteger insert = self.externalInsertIndex;
        CGFloat ph = self.externalPlaceholderWidth;
        CGFloat x = [self chipsOriginX];
        for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
            if (i == insert) {
                x += ph + self.spacing;
            }
            CGFloat w = [self widthForItem:self.items[(NSUInteger)i] chipWidth:chipW];
            if (i == modelIndex) {
                return NSMakeRect(x, y, w, self.barHeight);
            }
            x += w + self.spacing;
        }
        return NSZeroRect;
    }

    return [self rectForItemAtIndex:modelIndex chipWidth:chipW];
}

- (NSRect)placeholderRectChipWidth:(CGFloat)chipW {
    CGFloat y = (NSHeight(self.bounds) - self.barHeight) * 0.5;
    if (y < 0) {
        y = 0;
    }
    if ([self reorderGapActive]) {
        NSInteger src = self.dragSourceIndex;
        NSInteger dest = self.dropInsertIndex;
        if (src < 0 || dest < 0 || src >= (NSInteger)self.items.count) {
            return NSZeroRect;
        }
        CGFloat holeW = [self widthForItem:self.items[(NSUInteger)src] chipWidth:chipW];
        NSMutableArray<NSNumber *> *order = [NSMutableArray array];
        for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
            if (i == src) {
                continue;
            }
            [order addObject:@(i)];
        }
        [order sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            NSInteger va = [self shiftedIndex:a.integerValue source:src dest:dest];
            NSInteger vb = [self shiftedIndex:b.integerValue source:src dest:dest];
            if (va < vb) {
                return NSOrderedAscending;
            }
            if (va > vb) {
                return NSOrderedDescending;
            }
            return NSOrderedSame;
        }];

        CGFloat x = [self chipsOriginX];
        for (NSNumber *num in order) {
            NSInteger mi = num.integerValue;
            NSInteger vis = [self shiftedIndex:mi source:src dest:dest];
            if (vis >= dest) {
                return NSMakeRect(x, y, holeW, self.barHeight);
            }
            x += [self widthForItem:self.items[(NSUInteger)mi] chipWidth:chipW] + self.spacing;
        }
        return NSMakeRect(x, y, holeW, self.barHeight);
    }
    if ([self externalGapActive]) {
        NSInteger insert = self.externalInsertIndex;
        CGFloat ph = self.externalPlaceholderWidth;
        CGFloat x = [self chipsOriginX];
        for (NSInteger i = 0; i < insert && i < (NSInteger)self.items.count; i++) {
            x += [self widthForItem:self.items[(NSUInteger)i] chipWidth:chipW] + self.spacing;
        }
        return NSMakeRect(x, y, ph, self.barHeight);
    }
    return NSZeroRect;
}

- (void)drawRoundedChip:(NSRect)rect
                   fill:(NSColor *)fill
                 stroke:(NSColor *)stroke
            strokeWidth:(CGFloat)strokeWidth {
    CGFloat radius = 8.0;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [fill setFill];
    [path fill];
    if (stroke && strokeWidth > 0.0) {
        [stroke setStroke];
        path.lineWidth = strokeWidth;
        [path stroke];
    }
}

- (void)drawDashedChip:(NSRect)rect
                  fill:(NSColor *)fill
                stroke:(NSColor *)stroke
           strokeWidth:(CGFloat)strokeWidth {
    CGFloat radius = 8.0;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [fill setFill];
    [path fill];
    if (stroke && strokeWidth > 0.0) {
        [stroke setStroke];
        path.lineWidth = strokeWidth;
        CGFloat pattern[] = {3.5, 2.5};
        [path setLineDash:pattern count:2 phase:0];
        [path stroke];
    }
}

- (void)drawBusyOverlayForItem:(MLTaskbarItem *)item iconRect:(NSRect)iconRect {
    if (!item.busy || NSIsEmptyRect(iconRect)) {
        return;
    }
    NSRect disc = NSInsetRect(iconRect, 1.0, 1.0);
    [[NSColor colorWithCalibratedWhite:0.08 alpha:0.46] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:disc] fill];

    NSRect ringRect = NSInsetRect(iconRect, 5.0, 5.0);
    if (NSWidth(ringRect) < 8.0 || NSHeight(ringRect) < 8.0) {
        return;
    }
    [[NSColor colorWithCalibratedWhite:1.0 alpha:0.30] setStroke];
    NSBezierPath *track = [NSBezierPath bezierPathWithOvalInRect:ringRect];
    track.lineWidth = 2.0;
    [track stroke];

    NSBezierPath *arc = [NSBezierPath bezierPath];
    [arc appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(ringRect), NSMidY(ringRect))
                                    radius:NSWidth(ringRect) * 0.5
                                startAngle:self.busyAnimationPhase
                                  endAngle:self.busyAnimationPhase + 250.0
                                 clockwise:NO];
    [[NSColor colorWithCalibratedRed:0.25 green:0.62 blue:1.0 alpha:0.98] setStroke];
    arc.lineWidth = 2.2;
    arc.lineCapStyle = NSLineCapStyleRound;
    [arc stroke];
}

/**
 * Pulsing full-chip fill/stroke for turn-end attention.
 * Returns YES and replaces the normal card colors.
 */
- (BOOL)attentionChipColorsForItem:(MLTaskbarItem *)item
                              fill:(NSColor * _Nonnull * _Nonnull)fillOut
                            stroke:(NSColor * _Nonnull * _Nonnull)strokeOut {
    if (!item || item.busy || item.attention == MLTaskbarAttentionNone ||
        !fillOut || !strokeOut) {
        return NO;
    }
    /* Pulse whole card background: dim ↔ vivid. */
    CGFloat pulse = 0.40 + 0.55 * (0.5 + 0.5 * sin(self.attentionPulsePhase * M_PI * 2.0));
    if (item.attention == MLTaskbarAttentionError) {
        *fillOut = [NSColor colorWithCalibratedRed:0.98 green:0.78 blue:0.76 alpha:0.55 + pulse * 0.40];
        *strokeOut = [NSColor colorWithCalibratedRed:0.90 green:0.20 blue:0.18 alpha:0.55 + pulse * 0.45];
    } else {
        /* Success: teal / green card flash. */
        *fillOut = [NSColor colorWithCalibratedRed:0.72 green:0.94 blue:0.86 alpha:0.55 + pulse * 0.40];
        *strokeOut = [NSColor colorWithCalibratedRed:0.10 green:0.68 blue:0.52 alpha:0.55 + pulse * 0.45];
    }
    return YES;
}

- (void)drawAudioBadgeForItem:(MLTaskbarItem *)item iconRect:(NSRect)iconRect {
    if (!item || item.audioState == MLTaskbarAudioNone) {
        return;
    }
    CGFloat s = 14.0;
    /* Bottom-right of icon (flipped view: MinY is top — use MaxY for bottom). */
    NSRect badge = NSMakeRect(NSMaxX(iconRect) - s + 2.0,
                              NSMaxY(iconRect) - s + 1.0,
                              s,
                              s);
    [[NSColor colorWithCalibratedRed:0.12 green:0.45 blue:0.95 alpha:0.95] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:badge] fill];
    [[NSColor colorWithCalibratedWhite:1.0 alpha:0.9] setStroke];
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(badge, 0.5, 0.5)];
    ring.lineWidth = 1.0;
    [ring stroke];

    [[NSColor whiteColor] setFill];
    [[NSColor whiteColor] setStroke];
    CGFloat cx = NSMidX(badge);
    CGFloat cy = NSMidY(badge);
    NSBezierPath *body = [NSBezierPath bezierPath];
    [body moveToPoint:NSMakePoint(cx - 3.4, cy - 1.7)];
    [body lineToPoint:NSMakePoint(cx - 1.2, cy - 1.7)];
    [body lineToPoint:NSMakePoint(cx + 1.2, cy - 3.4)];
    [body lineToPoint:NSMakePoint(cx + 1.2, cy + 3.4)];
    [body lineToPoint:NSMakePoint(cx - 1.2, cy + 1.7)];
    [body lineToPoint:NSMakePoint(cx - 3.4, cy + 1.7)];
    [body closePath];
    [body fill];

    if (item.audioState == MLTaskbarAudioMuted) {
        NSBezierPath *slash = [NSBezierPath bezierPath];
        slash.lineWidth = 1.4;
        slash.lineCapStyle = NSLineCapStyleRound;
        [slash moveToPoint:NSMakePoint(cx - 3.8, cy - 3.8)];
        [slash lineToPoint:NSMakePoint(cx + 3.8, cy + 3.8)];
        [slash stroke];
    } else {
        NSBezierPath *wave = [NSBezierPath bezierPath];
        wave.lineWidth = 1.15;
        wave.lineCapStyle = NSLineCapStyleRound;
        [wave moveToPoint:NSMakePoint(cx + 2.2, cy - 2.0)];
        [wave curveToPoint:NSMakePoint(cx + 2.2, cy + 2.0)
             controlPoint1:NSMakePoint(cx + 3.7, cy - 1.1)
             controlPoint2:NSMakePoint(cx + 3.7, cy + 1.1)];
        [wave stroke];
    }
}

- (void)drawPlaceholderInRect:(NSRect)cell {
    if (NSIsEmptyRect(cell)) {
        return;
    }
    NSRect slot = NSInsetRect(cell, 1.0, 4.0);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:slot xRadius:8.0 yRadius:8.0];
    [[NSColor colorWithCalibratedRed:0.55 green:0.62 blue:0.75 alpha:0.22] setFill];
    [path fill];
    [[NSColor colorWithCalibratedRed:0.40 green:0.50 blue:0.70 alpha:0.55] setStroke];
    path.lineWidth = 1.5;
    CGFloat pattern[] = {4.0, 3.0};
    [path setLineDash:pattern count:2 phase:0];
    [path stroke];
}

- (void)drawSearchButtonInRect:(NSRect)cell {
    if (NSIsEmptyRect(cell)) {
        return;
    }
    NSColor *ink = [NSColor colorWithCalibratedRed:0.28 green:0.34 blue:0.44 alpha:0.92];
    NSImage *symbol = nil;
    if (@available(macOS 11.0, *)) {
        NSImage *raw = [NSImage imageWithSystemSymbolName:@"magnifyingglass"
                                 accessibilityDescription:nil];
        if (raw) {
            NSImageSymbolConfiguration *cfg =
                [NSImageSymbolConfiguration configurationWithPointSize:15.0
                                                                weight:NSFontWeightMedium
                                                                 scale:NSImageSymbolScaleMedium];
            symbol = [raw imageWithSymbolConfiguration:cfg] ?: raw;
        }
    }
    if (symbol) {
        CGFloat imgW = 18.0;
        CGFloat imgH = 18.0;
        NSRect r = NSMakeRect(NSMidX(cell) - imgW * 0.5,
                              NSMidY(cell) - imgH * 0.5,
                              imgW,
                              imgH);
        NSImage *drawn = [[NSImage alloc] initWithSize:r.size];
        [drawn lockFocus];
        NSRect local = NSMakeRect(0, 0, r.size.width, r.size.height);
        [symbol drawInRect:local
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1.0
            respectFlipped:YES
                     hints:nil];
        [ink set];
        NSRectFillUsingOperation(local, NSCompositingOperationSourceAtop);
        [drawn unlockFocus];
        [drawn drawInRect:r
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:nil];
        return;
    }

    CGFloat cx = NSMidX(cell) - 1.5;
    CGFloat cy = NSMidY(cell) + 1.0;
    CGFloat rad = 6.0;
    [ink setStroke];
    NSBezierPath *ring =
        [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - rad, cy - rad, rad * 2.0, rad * 2.0)];
    ring.lineWidth = 1.6;
    [ring stroke];
    NSBezierPath *handle = [NSBezierPath bezierPath];
    handle.lineWidth = 1.8;
    handle.lineCapStyle = NSLineCapStyleRound;
    [handle moveToPoint:NSMakePoint(cx + rad * 0.72, cy + rad * 0.72)];
    [handle lineToPoint:NSMakePoint(cx + rad * 1.55, cy + rad * 1.55)];
    [handle stroke];
}

- (void)drawCornerIcon:(MLTaskbarCornerIcon *)icon inRect:(NSRect)cell {
    if (!icon || NSIsEmptyRect(cell)) {
        return;
    }
    CGFloat sz = self.iconSize;
    NSRect iconRect = NSMakeRect(NSMidX(cell) - sz * 0.5, NSMidY(cell) - sz * 0.5, sz, sz);
    if (icon.appPath.length > 0) {
        NSImage *image = [self ml_displayIconForPath:icon.appPath];
        if (image) {
            [image drawInRect:iconRect
                     fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver
                     fraction:1.0
               respectFlipped:YES
                        hints:nil];
            return;
        }
    }

    /* keyOnly / missing app: keyboard glyph */
    NSColor *ink = [NSColor colorWithCalibratedRed:0.28 green:0.34 blue:0.44 alpha:0.92];
    NSImage *symbol = nil;
    if (@available(macOS 11.0, *)) {
        NSImage *raw = [NSImage imageWithSystemSymbolName:@"keyboard"
                                 accessibilityDescription:nil];
        if (raw) {
            NSImageSymbolConfiguration *cfg =
                [NSImageSymbolConfiguration configurationWithPointSize:15.0
                                                                weight:NSFontWeightMedium
                                                                 scale:NSImageSymbolScaleMedium];
            symbol = [raw imageWithSymbolConfiguration:cfg] ?: raw;
        }
    }
    if (symbol) {
        CGFloat imgW = 18.0;
        CGFloat imgH = 18.0;
        NSRect r = NSMakeRect(NSMidX(cell) - imgW * 0.5, NSMidY(cell) - imgH * 0.5, imgW, imgH);
        NSImage *drawn = [[NSImage alloc] initWithSize:r.size];
        [drawn lockFocus];
        NSRect local = NSMakeRect(0, 0, r.size.width, r.size.height);
        [symbol drawInRect:local
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1.0
            respectFlipped:YES
                     hints:nil];
        [ink set];
        NSRectFillUsingOperation(local, NSCompositingOperationSourceAtop);
        [drawn unlockFocus];
        [drawn drawInRect:r
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:nil];
        return;
    }
    [[NSColor colorWithCalibratedWhite:0.75 alpha:0.9] setFill];
    NSRectFill(NSInsetRect(iconRect, 4.0, 4.0));
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;

    /* Light bar backdrop */
    [[NSColor colorWithCalibratedRed:0.910 green:0.925 blue:0.949 alpha:0.94] setFill];
    NSRectFill(self.bounds);

    /* Soft top hairline for separation from desktop */
    [[NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:0.55] setFill];
    NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 1.0));
    [[NSColor colorWithCalibratedRed:0.72 green:0.76 blue:0.82 alpha:0.35] setFill];
    NSRectFill(NSMakeRect(0, NSHeight(self.bounds) - 1.0, NSWidth(self.bounds), 1.0));

    CGFloat chipW = [self windowChipWidth];

    NSColor *titleIdle = [NSColor colorWithCalibratedRed:0.122 green:0.161 blue:0.216 alpha:1.0];
    NSColor *titleActive = [NSColor colorWithCalibratedRed:0.078 green:0.188 blue:0.361 alpha:1.0];

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    ps.alignment = NSTextAlignmentLeft;

    NSDictionary *titleAttrs = @{
        NSFontAttributeName : [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName : titleIdle,
        NSParagraphStyleAttributeName : ps,
    };
    NSDictionary *activeTitleAttrs = @{
        NSFontAttributeName : [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName : titleActive,
        NSParagraphStyleAttributeName : ps,
    };

    NSColor *chipIdleFill = [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:0.96];
    NSColor *chipIdleStroke = [NSColor colorWithCalibratedRed:0.788 green:0.816 blue:0.859 alpha:1.0];
    NSColor *chipMinFill = [NSColor colorWithCalibratedRed:0.945 green:0.953 blue:0.969 alpha:1.0];
    NSColor *chipMinStroke = [NSColor colorWithCalibratedRed:0.827 green:0.847 blue:0.886 alpha:1.0];
    NSColor *chipActiveFill = [NSColor colorWithCalibratedRed:0.847 green:0.902 blue:0.980 alpha:1.0];
    NSColor *chipActiveStroke = [NSColor colorWithCalibratedRed:0.310 green:0.498 blue:0.910 alpha:1.0];

    [self drawSearchButtonInRect:[self searchButtonRect]];
    for (NSInteger i = 0; i < (NSInteger)self.cornerIcons.count; i++) {
        [self drawCornerIcon:self.cornerIcons[(NSUInteger)i] inRect:[self cornerIconRectAtIndex:i]];
    }

    if ([self reorderGapActive] || [self externalGapActive]) {
        [self drawPlaceholderInRect:[self placeholderRectChipWidth:chipW]];
    }

    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        MLTaskbarItem *item = self.items[(NSUInteger)i];
        NSRect cell = [self layoutRectForIndex:i chipWidth:chipW];
        if (NSIsEmptyRect(cell)) {
            continue;
        }

        BOOL pinnedOnly = [self isPinnedIconOnly:item];
        BOOL isActive = item.active && !pinnedOnly;
        BOOL dimmed = self.dragActive && i == self.dragSourceIndex;
        BOOL fileDropTarget = (!dimmed && i == self.fileDropHighlightIndex);

        if (pinnedOnly) {
            NSRect iconRect = NSMakeRect(NSMinX(cell) + (NSWidth(cell) - self.iconSize) * 0.5,
                                         NSMinY(cell) + (NSHeight(cell) - self.iconSize) * 0.5,
                                         self.iconSize,
                                         self.iconSize);
            if (fileDropTarget) {
                NSRect halo = NSInsetRect(iconRect, -4.0, -4.0);
                [[NSColor colorWithCalibratedRed:0.310 green:0.498 blue:0.910 alpha:0.28] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:halo xRadius:10.0 yRadius:10.0] fill];
            }
            NSImage *icon = [self ml_displayIconForPath:item.path];
            CGFloat frac = dimmed ? 0.25 : 1.0;
            if (icon) {
                [icon drawInRect:iconRect
                        fromRect:NSZeroRect
                       operation:NSCompositingOperationSourceOver
                        fraction:frac
                  respectFlipped:YES
                           hints:nil];
            } else {
                [[NSColor colorWithCalibratedRed:0.82 green:0.85 blue:0.90 alpha:frac] setFill];
                NSRectFill(iconRect);
            }
            if (!dimmed) {
                [self drawBusyOverlayForItem:item iconRect:iconRect];
            }
            if (fileDropTarget) {
                [[NSColor colorWithCalibratedRed:0.310 green:0.498 blue:0.910 alpha:0.95] setStroke];
                NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(iconRect, -2.0, -2.0)
                                                                    xRadius:8.0
                                                                    yRadius:8.0];
                ring.lineWidth = 2.0;
                [ring stroke];
            }
            continue;
        }

        NSRect chip = NSInsetRect(cell, 0.0, 3.0);
        if (dimmed) {
            [[NSColor colorWithCalibratedRed:0.90 green:0.92 blue:0.95 alpha:0.45] setFill];
            NSBezierPath *ph = [NSBezierPath bezierPathWithRoundedRect:chip xRadius:8.0 yRadius:8.0];
            [ph fill];
            continue;
        }

        BOOL noWindow = (item.kind == MLTaskbarItemRunningNoWindow);
        CGFloat contentFrac = noWindow ? 0.60 : 1.0;
        NSColor *attFill = nil;
        NSColor *attStroke = nil;
        BOOL attentionFlash = [self attentionChipColorsForItem:item fill:&attFill stroke:&attStroke];
        if (attentionFlash) {
            [self drawRoundedChip:chip fill:attFill stroke:attStroke strokeWidth:1.6];
        } else if (noWindow) {
            NSColor *noWinFill = [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:0.72];
            NSColor *noWinStroke = [NSColor colorWithCalibratedRed:0.70 green:0.74 blue:0.80 alpha:0.90];
            [self drawDashedChip:chip fill:noWinFill stroke:noWinStroke strokeWidth:1.25];
        } else if (isActive) {
            [self drawRoundedChip:chip
                             fill:chipActiveFill
                           stroke:chipActiveStroke
                      strokeWidth:1.5];
        } else if (item.minimized) {
            [self drawRoundedChip:chip
                             fill:chipMinFill
                           stroke:chipMinStroke
                      strokeWidth:1.0];
        } else {
            [self drawRoundedChip:chip
                             fill:chipIdleFill
                           stroke:chipIdleStroke
                      strokeWidth:1.0];
        }

        NSRect iconRect = NSMakeRect(NSMinX(chip) + 6.0,
                                     NSMinY(chip) + (NSHeight(chip) - self.iconSize) * 0.5,
                                     self.iconSize,
                                     self.iconSize);
        NSImage *icon = [self ml_displayIconForPath:item.path];
        if (icon) {
            [icon drawInRect:iconRect
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:contentFrac
              respectFlipped:YES
                       hints:nil];
        } else {
            [[NSColor colorWithCalibratedRed:0.82 green:0.85 blue:0.90 alpha:contentFrac] setFill];
            NSBezierPath *ph = [NSBezierPath bezierPathWithRoundedRect:iconRect xRadius:6.0 yRadius:6.0];
            [ph fill];
        }
        [self drawBusyOverlayForItem:item iconRect:iconRect];
        [self drawAudioBadgeForItem:item iconRect:iconRect];

        NSRect titleRect = NSMakeRect(NSMaxX(iconRect) + 6.0,
                                      NSMinY(chip) + (NSHeight(chip) - 14.0) * 0.5,
                                      NSMaxX(chip) - (NSMaxX(iconRect) + 6.0) - 8.0,
                                      14.0);
        if (titleRect.size.width > 8.0 && item.title.length > 0) {
            NSDictionary *baseAttrs = (isActive && !noWindow) ? activeTitleAttrs : titleAttrs;
            if (noWindow) {
                NSMutableDictionary *muted = [baseAttrs mutableCopy];
                NSColor *c = titleIdle;
                muted[NSForegroundColorAttributeName] =
                    [c colorWithAlphaComponent:0.60];
                [item.title drawInRect:titleRect withAttributes:muted];
            } else {
                [item.title drawInRect:titleRect withAttributes:baseAttrs];
            }
        }

        if (fileDropTarget) {
            [[NSColor colorWithCalibratedRed:0.310 green:0.498 blue:0.910 alpha:0.18] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:chip xRadius:8.0 yRadius:8.0] fill];
            [[NSColor colorWithCalibratedRed:0.310 green:0.498 blue:0.910 alpha:0.95] setStroke];
            NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(chip, 0.5, 0.5)
                                                                xRadius:8.0
                                                                yRadius:8.0];
            ring.lineWidth = 2.0;
            [ring stroke];
        }
    }
}

#pragma mark - Ghost

- (NSImage *)snapshotImageForItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.items.count) {
        return nil;
    }
    NSRect cell = [self rectForItemAtIndex:index];
    if (NSIsEmptyRect(cell)) {
        return nil;
    }
    MLTaskbarItem *item = self.items[(NSUInteger)index];
    NSImage *icon = [self ml_displayIconForPath:item.path];
    NSImage *img = [[NSImage alloc] initWithSize:cell.size];
    [img lockFocus];
    if ([self isPinnedIconOnly:item]) {
        NSRect iconRect = NSMakeRect((cell.size.width - self.iconSize) * 0.5,
                                     (cell.size.height - self.iconSize) * 0.5,
                                     self.iconSize,
                                     self.iconSize);
        if (icon) {
            [icon drawInRect:iconRect
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:0.92
              respectFlipped:YES
                       hints:nil];
        }
    } else {
        BOOL noWindow = (item.kind == MLTaskbarItemRunningNoWindow);
        NSRect chip = NSMakeRect(0, 3.0, cell.size.width, cell.size.height - 6.0);
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:chip xRadius:8.0 yRadius:8.0];
        if (noWindow) {
            [[NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:0.72] setFill];
            [path fill];
            [[NSColor colorWithCalibratedRed:0.70 green:0.74 blue:0.80 alpha:0.90] setStroke];
            path.lineWidth = 1.25;
            CGFloat pattern[] = {3.5, 2.5};
            [path setLineDash:pattern count:2 phase:0];
            [path stroke];
        } else {
            [[NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:0.92] setFill];
            [path fill];
        }
        NSRect iconRect = NSMakeRect(6.0, (cell.size.height - self.iconSize) * 0.5, self.iconSize, self.iconSize);
        CGFloat frac = noWindow ? 0.60 : 0.92;
        if (icon) {
            [icon drawInRect:iconRect
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:frac
              respectFlipped:YES
                       hints:nil];
        }
        if (item.title.length > 0) {
            NSRect titleRect = NSMakeRect(NSMaxX(iconRect) + 6.0,
                                          (cell.size.height - 14.0) * 0.5,
                                          cell.size.width - NSMaxX(iconRect) - 14.0,
                                          14.0);
            NSDictionary *attrs = @{
                NSFontAttributeName : [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
                NSForegroundColorAttributeName :
                    [NSColor colorWithCalibratedRed:0.122
                                               green:0.161
                                                blue:0.216
                                               alpha:noWindow ? 0.55 : 0.9],
            };
            [item.title drawInRect:titleRect withAttributes:attrs];
        }
    }
    [img unlockFocus];
    return img;
}

- (void)destroyGhostWindow {
    if (self.ghostWindow) {
        [self.ghostWindow orderOut:nil];
        self.ghostWindow = nil;
    }
    self.ghostImageView = nil;
}

- (void)beginGhostForIndex:(NSInteger)index atViewPoint:(NSPoint)p {
    [self destroyGhostWindow];
    NSRect cell = [self rectForItemAtIndex:index];
    NSImage *img = [self snapshotImageForItemAtIndex:index];
    if (!img || NSIsEmptyRect(cell)) {
        return;
    }
    self.dragOffsetInCell = NSMakePoint(p.x - NSMinX(cell), p.y - NSMinY(cell));

    NSRect screenCell = [self convertRect:cell toView:nil];
    screenCell = [self.window convertRectToScreen:screenCell];

    NSWindow *gw = [[NSWindow alloc] initWithContentRect:screenCell
                                               styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    gw.opaque = NO;
    gw.backgroundColor = [NSColor clearColor];
    gw.hasShadow = YES;
    gw.level = NSFloatingWindowLevel + 2;
    gw.ignoresMouseEvents = YES;
    gw.releasedWhenClosed = NO;

    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, screenCell.size.width, screenCell.size.height)];
    iv.image = img;
    iv.imageScaling = NSImageScaleAxesIndependently;
    iv.wantsLayer = YES;
    iv.alphaValue = 0.92;
    gw.contentView = iv;

    self.ghostWindow = gw;
    self.ghostImageView = iv;
    [gw orderFront:nil];
}

- (void)moveGhostToScreenPoint:(NSPoint)screenPoint {
    if (!self.ghostWindow) {
        return;
    }
    NSSize sz = self.ghostWindow.frame.size;
    /* screenPoint is cursor; offset was in flipped view coords — approximate with x only + center y */
    CGFloat x = screenPoint.x - self.dragOffsetInCell.x;
    CGFloat y = screenPoint.y - (sz.height - self.dragOffsetInCell.y);
    [self.ghostWindow setFrameOrigin:NSMakePoint(x, y)];
}

#pragma mark - Mouse

- (BOOL)allowsDragNow {
    if (self.menuIndex >= 0) {
        return NO;
    }
    if ([self.delegate respondsToSelector:@selector(taskbarViewShouldBeginDrag:)]) {
        return [self.delegate taskbarViewShouldBeginDrag:self];
    }
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    if (event.type == NSEventTypeRightMouseDown || (event.modifierFlags & NSEventModifierFlagControl)) {
        return;
    }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    self.pendingAudioBadgeIndex = -1;
    self.pendingSearchButtonClick = NO;
    self.pendingCornerIconIndex = -1;
    NSRect searchRect = [self searchButtonRect];
    if (!NSIsEmptyRect(searchRect) && NSPointInRect(p, searchRect)) {
        self.pendingSearchButtonClick = YES;
        self.dragTracking = NO;
        self.dragActive = NO;
        self.dragSourceIndex = -1;
        return;
    }
    NSInteger cornerIdx = [self cornerIconIndexAtPoint:p];
    if (cornerIdx >= 0) {
        self.pendingCornerIconIndex = cornerIdx;
        self.dragTracking = NO;
        self.dragActive = NO;
        self.dragSourceIndex = -1;
        return;
    }
    NSInteger idx = [self indexAtPoint:p];
    if (idx < 0) {
        self.dragTracking = NO;
        self.dragActive = NO;
        self.dragSourceIndex = -1;
        return;
    }
    NSRect badge = [self audioBadgeRectForItemAtIndex:idx];
    if (!NSIsEmptyRect(badge) && NSPointInRect(p, badge)) {
        /* Badge click — no chip drag / activate. */
        self.pendingAudioBadgeIndex = idx;
        self.dragTracking = NO;
        self.dragActive = NO;
        self.dragSourceIndex = -1;
        return;
    }
    MLTaskbarItem *hitItem = self.items[(NSUInteger)idx];
    /* RunningNoWindow: click to activate/open only — no reorder (order is rebuild-derived). */
    BOOL allowDrag = [self allowsDragNow] && hitItem.kind != MLTaskbarItemRunningNoWindow;
    self.dragTracking = allowDrag;
    self.dragActive = NO;
    self.dragSourceIndex = idx;
    self.dragStartPoint = p;
    self.dropInsertIndex = -1;
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.dragTracking || self.dragSourceIndex < 0) {
        return;
    }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (!self.dragActive) {
        CGFloat dx = p.x - self.dragStartPoint.x;
        CGFloat dy = p.y - self.dragStartPoint.y;
        if ((dx * dx + dy * dy) < 16.0) {
            return;
        }
        if (![self allowsDragNow]) {
            self.dragTracking = NO;
            return;
        }
        self.dragActive = YES;
        self.localDragZone = [self zoneForIndex:self.dragSourceIndex];
        self.dropInsertIndex = self.dragSourceIndex;
        self.gapAnimFromDest = self.dragSourceIndex;
        self.gapAnimStart = 0;
        [self beginGhostForIndex:self.dragSourceIndex atViewPoint:p];
        if ([self.delegate respondsToSelector:@selector(taskbarView:beganDragAtIndex:)]) {
            [self.delegate taskbarView:self beganDragAtIndex:self.dragSourceIndex];
        }
        [self setNeedsDisplay:YES];
    }

    NSPoint screenPt = [NSEvent mouseLocation];
    [self moveGhostToScreenPoint:screenPt];
    if ([self.delegate respondsToSelector:@selector(taskbarView:draggedToScreenPoint:)]) {
        [self.delegate taskbarView:self draggedToScreenPoint:screenPt];
    } else {
        MLTaskbarChipZone zone = self.localDragZone;
        NSInteger dest = [self destinationIndexAtPoint:p inZone:zone sourceIndex:self.dragSourceIndex];
        if (dest >= 0) {
            [self setDropInsertIndexAnimated:dest];
        }
    }
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSPoint screenPt = [NSEvent mouseLocation];
    BOOL wasDragging = self.dragActive;
    NSInteger src = self.dragSourceIndex;
    NSInteger audioIdx = self.pendingAudioBadgeIndex;
    BOOL searchClick = self.pendingSearchButtonClick;
    NSInteger cornerClick = self.pendingCornerIconIndex;
    self.pendingAudioBadgeIndex = -1;
    self.pendingSearchButtonClick = NO;
    self.pendingCornerIconIndex = -1;

    if (wasDragging) {
        if ([self.delegate respondsToSelector:@selector(taskbarView:endedDragAtScreenPoint:cancelled:)]) {
            [self.delegate taskbarView:self endedDragAtScreenPoint:screenPt cancelled:NO];
        }
        [self endDragVisualsKeepingPreview:NO];
        return;
    }

    self.dragTracking = NO;
    self.dragActive = NO;
    self.dragSourceIndex = -1;

    if (searchClick) {
        NSRect searchRect = [self searchButtonRect];
        if (!NSIsEmptyRect(searchRect) && NSPointInRect(p, searchRect) &&
            [self.delegate respondsToSelector:@selector(taskbarViewDidClickSearchButton:)]) {
            [self.delegate taskbarViewDidClickSearchButton:self];
        }
        return;
    }

    if (cornerClick >= 0) {
        NSInteger hit = [self cornerIconIndexAtPoint:p];
        if (hit == cornerClick &&
            [self.delegate respondsToSelector:@selector(taskbarView:didClickCornerIconAtIndex:)]) {
            [self.delegate taskbarView:self didClickCornerIconAtIndex:hit];
        }
        return;
    }

    if (audioIdx >= 0) {
        NSRect badge = [self audioBadgeRectForItemAtIndex:audioIdx];
        if (!NSIsEmptyRect(badge) && NSPointInRect(p, badge) &&
            [self.delegate respondsToSelector:@selector(taskbarView:didClickAudioBadgeAtIndex:)]) {
            [self.delegate taskbarView:self didClickAudioBadgeAtIndex:audioIdx];
        }
        return;
    }

    if (src >= 0 && [self.delegate respondsToSelector:@selector(taskbarView:didClickItemAtIndex:)]) {
        [self.delegate taskbarView:self didClickItemAtIndex:src];
    }
}

- (void)endDragVisualsKeepingPreview:(BOOL)keepPreview {
    [self destroyGhostWindow];
    self.dragTracking = NO;
    self.dragActive = NO;
    if (!keepPreview) {
        [self clearDragPreview];
        self.dragSourceIndex = -1;
    }
}

- (void)cancelActiveDrag {
    [self endDragVisualsKeepingPreview:NO];
}

- (NSMenuItem *)menuItemWithTitle:(NSString *)title
                           action:(MLTaskbarMenuAction)action
                          enabled:(BOOL)enabled {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(contextMenuAction:)
                                           keyEquivalent:@""];
    item.target = self;
    item.tag = (NSInteger)action;
    item.enabled = enabled;
    return item;
}

- (NSMenu *)meolaunchSubmenu {
    NSMenu *sub = [[NSMenu alloc] initWithTitle:[MLStrings t:@"taskbar.submenu.meolaunch"]];
    [sub addItem:[self menuItemWithTitle:[MLStrings t:@"taskbar.about"]
                                  action:MLTaskbarMenuActionAbout
                                 enabled:YES]];
    [sub addItem:[self menuItemWithTitle:[MLStrings t:@"menu.preferences"]
                                  action:MLTaskbarMenuActionPreferences
                                 enabled:YES]];
    [sub addItem:[NSMenuItem separatorItem]];
    [sub addItem:[self menuItemWithTitle:[MLStrings t:@"menu.quit"]
                                  action:MLTaskbarMenuActionQuit
                                 enabled:YES]];
    return sub;
}

- (NSString *)ml_displayNameForHiddenPath:(NSString *)path {
    if (path.length == 0) {
        return @"";
    }
    NSString *name = [[NSFileManager defaultManager] displayNameAtPath:path];
    if (name.length == 0) {
        name = path.lastPathComponent.stringByDeletingPathExtension;
    }
    if (name.length == 0) {
        name = path;
    }
    return name;
}

- (NSMenu *)hiddenChipsSubmenuWithPaths:(NSArray<NSString *> *)paths {
    NSMenu *sub = [[NSMenu alloc] initWithTitle:[MLStrings t:@"taskbar.show_hidden_chips"]];
    if (paths.count == 0) {
        NSMenuItem *empty = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.hidden_chips_empty"]
                                                       action:nil
                                                keyEquivalent:@""];
        empty.enabled = NO;
        [sub addItem:empty];
        return sub;
    }
    for (NSString *path in paths) {
        if (path.length == 0) {
            continue;
        }
        NSMenuItem *item =
            [[NSMenuItem alloc] initWithTitle:[self ml_displayNameForHiddenPath:path]
                                       action:@selector(unhideChipMenuAction:)
                                keyEquivalent:@""];
        item.target = self;
        item.representedObject = path;
        item.tag = (NSInteger)MLTaskbarMenuActionUnhideHiddenChip;
        NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:path];
        if (icon) {
            icon = [icon copy];
            icon.size = NSMakeSize(16, 16);
            item.image = icon;
        }
        [sub addItem:item];
    }
    return sub;
}

- (void)rightMouseDown:(NSEvent *)event {
    if (self.dragActive) {
        if ([self.delegate respondsToSelector:@selector(taskbarView:endedDragAtScreenPoint:cancelled:)]) {
            [self.delegate taskbarView:self endedDragAtScreenPoint:[NSEvent mouseLocation] cancelled:YES];
        }
        [self endDragVisualsKeepingPreview:NO];
    }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    if (idx >= (NSInteger)self.items.count) {
        idx = -1;
    }
    self.menuIndex = idx;

    MLTaskbarMenuFlags *flags = [[MLTaskbarMenuFlags alloc] init];
    flags.hiddenChipPaths = @[];
    if ([self.delegate respondsToSelector:@selector(taskbarView:menuFlags:forIndex:)]) {
        [self.delegate taskbarView:self menuFlags:flags forIndex:idx];
    } else if (idx >= 0) {
        MLTaskbarItem *chip = self.items[(NSUInteger)idx];
        flags.hasWindow = (chip.kind == MLTaskbarItemRunningWindow && chip.windowID != 0);
        flags.canQuitProcess = (chip.kind == MLTaskbarItemRunningNoWindow && chip.pid > 0);
        flags.minimized = chip.minimized;
        flags.pinned = chip.pinned;
        flags.fullscreenSupported = flags.hasWindow;
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Taskbar"];

    if (idx >= 0) {
        BOOL winOK = flags.hasWindow && AXIsProcessTrusted();
        BOOL closeOK = winOK || flags.canQuitProcess;
        [menu addItem:[self menuItemWithTitle:[MLStrings t:@"taskbar.close"]
                                       action:MLTaskbarMenuActionClose
                                      enabled:closeOK]];
        NSString *minTitle = flags.minimized ? [MLStrings t:@"taskbar.restore"]
                                             : [MLStrings t:@"taskbar.minimize"];
        [menu addItem:[self menuItemWithTitle:minTitle
                                       action:MLTaskbarMenuActionMinimizeToggle
                                      enabled:winOK]];
        NSString *fsTitle = flags.fullscreen ? [MLStrings t:@"taskbar.exit_fullscreen"]
                                             : [MLStrings t:@"taskbar.enter_fullscreen"];
        [menu addItem:[self menuItemWithTitle:fsTitle
                                       action:MLTaskbarMenuActionFullscreenToggle
                                      enabled:(winOK && flags.fullscreenSupported)]];
        [menu addItem:[NSMenuItem separatorItem]];

        NSString *pinTitle = flags.pinned ? [MLStrings t:@"taskbar.unpin"]
                                          : [MLStrings t:@"taskbar.pin"];
        [menu addItem:[self menuItemWithTitle:pinTitle
                                       action:MLTaskbarMenuActionPinToggle
                                      enabled:YES]];
        /* After hide, chip leaves the bar — title is always「隐藏」on visible chips. */
        [menu addItem:[self menuItemWithTitle:[MLStrings t:@"taskbar.hide_chip"]
                                       action:MLTaskbarMenuActionHideChipToggle
                                      enabled:flags.canToggleHideChip && !flags.taskChipHidden]];
        if (flags.audioMuteAvailable) {
            NSString *muteTitle = flags.audioMuted ? [MLStrings t:@"taskbar.audio.unmute"]
                                                   : [MLStrings t:@"taskbar.audio.mute"];
            [menu addItem:[self menuItemWithTitle:muteTitle
                                           action:MLTaskbarMenuActionAudioMuteToggle
                                          enabled:YES]];
        }
        [menu addItem:[NSMenuItem separatorItem]];
    }

    NSArray<NSString *> *hiddenPaths = flags.hiddenChipPaths ?: @[];
    NSMenuItem *hiddenRoot =
        [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.show_hidden_chips"]
                                   action:nil
                            keyEquivalent:@""];
    hiddenRoot.submenu = [self hiddenChipsSubmenuWithPaths:hiddenPaths];
    hiddenRoot.enabled = YES;
    [menu addItem:hiddenRoot];

    NSMenuItem *searchToggle =
        [self menuItemWithTitle:[MLStrings t:@"taskbar.show_search_button"]
                         action:MLTaskbarMenuActionSearchButtonToggle
                        enabled:YES];
    searchToggle.state = self.showsSearchButton ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:searchToggle];
    [menu addItem:[NSMenuItem separatorItem]];

    BOOL canAddCorner = self.allCornerIcons.count < MLTaskbarCornerIconMaxCount;
    [menu addItem:[self menuItemWithTitle:[MLStrings t:@"taskbar.corner_icon.add"]
                                   action:MLTaskbarMenuActionAddCornerIcon
                                  enabled:canAddCorner]];
    NSMenuItem *cornerRoot =
        [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.corner_icon.submenu"]
                                   action:nil
                            keyEquivalent:@""];
    cornerRoot.submenu = [self cornerIconsSubmenu];
    cornerRoot.enabled = YES;
    [menu addItem:cornerRoot];
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *mlRoot = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.submenu.meolaunch"]
                                                    action:nil
                                             keyEquivalent:@""];
    mlRoot.submenu = [self meolaunchSubmenu];
    [menu addItem:mlRoot];

    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (NSMenu *)cornerIconsSubmenu {
    NSMenu *sub = [[NSMenu alloc] initWithTitle:@"CornerIcons"];
    NSArray<MLTaskbarCornerIcon *> *all = self.allCornerIcons ?: @[];
    if (all.count == 0) {
        NSMenuItem *empty =
            [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.corner_icon.empty"]
                                       action:nil
                                keyEquivalent:@""];
        empty.enabled = NO;
        [sub addItem:empty];
        return sub;
    }
    for (MLTaskbarCornerIcon *icon in all) {
        NSString *keys = [MLHotKeyDisplay displayStringForKeyCode:icon.keyCode
                                                          command:icon.command
                                                           option:icon.option
                                                          control:icon.control
                                                            shift:icon.shift];
        NSString *title;
        if (icon.appPath.length > 0 && keys.length > 0) {
            title = [NSString stringWithFormat:@"%@  %@", [icon displayName], keys];
        } else if (keys.length > 0) {
            title = keys;
        } else {
            title = [icon displayName];
        }
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                      action:@selector(toggleCornerIconMenuAction:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = icon.itemId;
        item.state = icon.visible ? NSControlStateValueOn : NSControlStateValueOff;
        [sub addItem:item];
    }
    [sub addItem:[NSMenuItem separatorItem]];
    NSMenuItem *deleteRoot =
        [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"taskbar.corner_icon.delete_submenu"]
                                   action:nil
                            keyEquivalent:@""];
    NSMenu *deleteSub = [[NSMenu alloc] initWithTitle:@"DeleteCornerIcons"];
    for (MLTaskbarCornerIcon *icon in all) {
        NSMenuItem *del = [[NSMenuItem alloc] initWithTitle:[icon displayName]
                                                     action:@selector(deleteCornerIconMenuAction:)
                                              keyEquivalent:@""];
        del.target = self;
        del.representedObject = icon.itemId;
        [deleteSub addItem:del];
    }
    deleteRoot.submenu = deleteSub;
    [sub addItem:deleteRoot];
    return sub;
}

- (void)toggleCornerIconMenuAction:(NSMenuItem *)sender {
    self.menuIndex = -1;
    NSString *itemId = nil;
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        itemId = (NSString *)sender.representedObject;
    }
    if (itemId.length == 0) {
        return;
    }
    if ([self.delegate respondsToSelector:@selector(taskbarView:didToggleCornerIconId:)]) {
        [self.delegate taskbarView:self didToggleCornerIconId:itemId];
    }
}

- (void)deleteCornerIconMenuAction:(NSMenuItem *)sender {
    self.menuIndex = -1;
    NSString *itemId = nil;
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        itemId = (NSString *)sender.representedObject;
    }
    if (itemId.length == 0) {
        return;
    }
    if ([self.delegate respondsToSelector:@selector(taskbarView:didDeleteCornerIconId:)]) {
        [self.delegate taskbarView:self didDeleteCornerIconId:itemId];
    }
}

- (void)contextMenuAction:(NSMenuItem *)sender {
    MLTaskbarMenuAction action = (MLTaskbarMenuAction)sender.tag;
    NSInteger idx = self.menuIndex;
    self.menuIndex = -1;
    if ([self.delegate respondsToSelector:@selector(taskbarView:didSelectAction:atIndex:)]) {
        [self.delegate taskbarView:self didSelectAction:action atIndex:idx];
    }
}

- (void)unhideChipMenuAction:(NSMenuItem *)sender {
    self.menuIndex = -1;
    NSString *path = nil;
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        path = (NSString *)sender.representedObject;
    }
    if (path.length == 0) {
        return;
    }
    if ([self.delegate respondsToSelector:@selector(taskbarView:didSelectUnhidePath:)]) {
        [self.delegate taskbarView:self didSelectUnhidePath:path];
    }
}

#pragma mark - External file drop (NSDraggingDestination)

- (BOOL)ml_pasteboardHasFileURLs:(NSPasteboard *)pb {
    if (!pb) {
        return NO;
    }
    NSArray *urls = [pb readObjectsForClasses:@[ [NSURL class] ]
                                      options:@{ NSPasteboardURLReadingFileURLsOnlyKey : @YES }];
    return urls.count > 0;
}

- (NSArray<NSURL *> *)ml_fileURLsFromPasteboard:(NSPasteboard *)pb {
    if (!pb) {
        return @[];
    }
    NSArray *urls = [pb readObjectsForClasses:@[ [NSURL class] ]
                                      options:@{ NSPasteboardURLReadingFileURLsOnlyKey : @YES }];
    if (urls.count == 0) {
        return @[];
    }
    NSMutableArray<NSURL *> *out = [NSMutableArray arrayWithCapacity:urls.count];
    for (id obj in urls) {
        if (![obj isKindOfClass:[NSURL class]]) {
            continue;
        }
        NSURL *u = (NSURL *)obj;
        if (u.isFileURL) {
            [out addObject:u];
        }
    }
    return out;
}

- (void)ml_setFileDropHighlightIndex:(NSInteger)index {
    if (self.fileDropHighlightIndex == index) {
        return;
    }
    self.fileDropHighlightIndex = index;
    [self setNeedsDisplay:YES];
    /* Spring-load: highlight means activate now, not on mouse-up. */
    if (index >= 0 &&
        index < (NSInteger)self.items.count &&
        [self.delegate respondsToSelector:@selector(taskbarView:didHoverFileDropAtIndex:)]) {
        [self.delegate taskbarView:self didHoverFileDropAtIndex:index];
    }
}

- (void)ml_clearFileDropHighlight {
    [self ml_setFileDropHighlightIndex:-1];
}

- (NSDragOperation)ml_fileDropOperationForEvent:(id<NSDraggingInfo>)sender {
    if (self.dragActive) {
        return NSDragOperationNone;
    }
    NSPoint p = [self convertPoint:sender.draggingLocation fromView:nil];
    if (!NSIsEmptyRect([self searchButtonRect]) && NSPointInRect(p, [self searchButtonRect])) {
        return NSDragOperationNone;
    }
    if ([self cornerIconIndexAtPoint:p] >= 0) {
        return NSDragOperationNone;
    }
    if (![self ml_pasteboardHasFileURLs:sender.draggingPasteboard]) {
        return NSDragOperationNone;
    }
    NSInteger idx = [self indexAtPoint:p];
    if (idx < 0 || idx >= (NSInteger)self.items.count) {
        [self ml_clearFileDropHighlight];
        return NSDragOperationNone;
    }
    MLTaskbarItem *item = self.items[(NSUInteger)idx];
    if (item.path.length == 0) {
        [self ml_clearFileDropHighlight];
        return NSDragOperationNone;
    }
    [self ml_setFileDropHighlightIndex:idx];
    return NSDragOperationGeneric;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [self ml_fileDropOperationForEvent:sender];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return [self ml_fileDropOperationForEvent:sender];
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self ml_clearFileDropHighlight];
}

- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self ml_clearFileDropHighlight];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return [self ml_fileDropOperationForEvent:sender] != NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSInteger idx = self.fileDropHighlightIndex;
    if (idx < 0) {
        NSPoint p = [self convertPoint:sender.draggingLocation fromView:nil];
        idx = [self indexAtPoint:p];
    }
    [self ml_clearFileDropHighlight];
    if (idx < 0 || idx >= (NSInteger)self.items.count) {
        return NO;
    }
    if (![self.delegate respondsToSelector:@selector(taskbarView:didDropFileURLs:atIndex:)]) {
        return NO;
    }
    NSArray<NSURL *> *urls = [self ml_fileURLsFromPasteboard:sender.draggingPasteboard];
    [self.delegate taskbarView:self didDropFileURLs:urls atIndex:idx];
    return YES;
}

@end
