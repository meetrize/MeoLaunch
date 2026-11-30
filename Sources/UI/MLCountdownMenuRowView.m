#import "MLCountdownMenuRowView.h"

@interface MLCountdownPillLabel : NSView
@property (nonatomic, copy) NSString *text;
@end

@implementation MLCountdownPillLabel

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _text = @"";
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setText:(NSString *)text {
    _text = [text copy] ?: @"";
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}

- (NSSize)intrinsicContentSize {
    NSDictionary *attrs = @{
        NSFontAttributeName : [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
    };
    NSSize s = [self.text sizeWithAttributes:attrs];
    return NSMakeSize(ceil(s.width) + 14, 18);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:9 yRadius:9];
    NSColor *fill = [NSColor colorWithCalibratedWhite:0.95 alpha:1.0];
    if (@available(macOS 10.14, *)) {
        if ([NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[
                NSAppearanceNameDarkAqua, NSAppearanceNameAqua
            ]] == NSAppearanceNameDarkAqua) {
            fill = [NSColor colorWithCalibratedWhite:0.92 alpha:1.0];
        }
    }
    [fill setFill];
    [path fill];
    NSDictionary *attrs = @{
        NSFontAttributeName : [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName : [NSColor blackColor],
    };
    NSSize s = [self.text sizeWithAttributes:attrs];
    NSPoint p = NSMakePoint(ceil((NSWidth(bounds) - s.width) / 2.0),
                            ceil((NSHeight(bounds) - s.height) / 2.0));
    [self.text drawAtPoint:p withAttributes:attrs];
}

@end

@interface MLCountdownMenuRowView ()
@property (nonatomic, strong) MLCountdownPillLabel *pill;
@property (nonatomic, strong) NSTextField *remainingField;
@property (nonatomic, strong) NSButton *moreButton;
@end

@implementation MLCountdownMenuRowView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _pill = [[MLCountdownPillLabel alloc] initWithFrame:NSZeroRect];
        [self addSubview:_pill];
        _remainingField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        _remainingField.editable = NO;
        _remainingField.bordered = NO;
        _remainingField.drawsBackground = NO;
        _remainingField.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        _remainingField.textColor = [NSColor labelColor];
        [self addSubview:_remainingField];
        _moreButton = [NSButton buttonWithTitle:@"···"
                                         target:self
                                         action:@selector(moreClicked:)];
        _moreButton.bezelStyle = NSBezelStyleInline;
        _moreButton.bordered = NO;
        _moreButton.font = [NSFont systemFontOfSize:11];
        [self addSubview:_moreButton];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setExpired:(BOOL)expired {
    _expired = expired;
    self.remainingField.textColor =
        expired ? [NSColor secondaryLabelColor] : [NSColor labelColor];
}

- (void)setPillTitle:(NSString *)title remaining:(NSString *)remaining {
    self.pill.text = title ?: @"";
    self.remainingField.stringValue = remaining ?: @"";
    [self layoutSubtree];
}

- (void)layoutSubtree {
    CGFloat h = NSHeight(self.bounds);
    if (h < 1) {
        h = 22;
    }
    CGFloat moreW = 28;
    self.moreButton.frame = NSMakeRect(NSWidth(self.bounds) - moreW - 4, floor((h - 18) / 2.0), moreW, 18);

    NSSize pillSize = self.pill.intrinsicContentSize;
    CGFloat maxPill = NSWidth(self.bounds) * 0.45;
    CGFloat pillW = MIN(pillSize.width, maxPill);
    self.pill.frame = NSMakeRect(8, floor((h - 18) / 2.0), pillW, 18);

    CGFloat remX = NSMaxX(self.pill.frame) + 10;
    CGFloat remW = MAX(40, NSMinX(self.moreButton.frame) - remX - 4);
    self.remainingField.frame = NSMakeRect(remX, floor((h - 18) / 2.0), remW, 18);
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self layoutSubtree];
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, self.moreButton.frame)) {
        return;
    }
    if (self.target && self.action && [self.target respondsToSelector:self.action]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self.target performSelector:self.action withObject:self];
#pragma clang diagnostic pop
    }
}

- (void)moreClicked:(id)sender {
    (void)sender;
    if (self.target && self.moreAction && [self.target respondsToSelector:self.moreAction]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self.target performSelector:self.moreAction withObject:self];
#pragma clang diagnostic pop
    }
}

- (NSString *)accessibilityLabel {
    return [NSString stringWithFormat:@"%@ %@", self.pill.text, self.remainingField.stringValue];
}

@end
