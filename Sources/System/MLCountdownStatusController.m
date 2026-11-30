#import "MLCountdownStatusController.h"

#import "MLCountdownFormatter.h"
#import "MLCountdownStore.h"

@interface MLCountdownStatusController ()
@property (nonatomic, weak) MLCountdownStore *store;
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong, nullable) NSTimer *timer;
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, copy) NSString *lastTitle;
@end

@implementation MLCountdownStatusController

- (instancetype)initWithStore:(MLCountdownStore *)store {
    self = [super init];
    if (self) {
        _store = store;
        _lastTitle = @"";
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)start {
    if (self.running) {
        [self refresh];
        return;
    }
    self.running = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(storeDidChange:)
                                                 name:MLCountdownDidChangeNotification
                                               object:self.store];
    [self refresh];
    [self scheduleMinuteTimer];
}

- (void)stop {
    if (!self.running && !self.statusItem && !self.timer) {
        return;
    }
    self.running = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:MLCountdownDidChangeNotification
                                                  object:self.store];
    [self.timer invalidate];
    self.timer = nil;
    self.lastTitle = @"";
    [self removeStatusItem];
}

- (void)storeDidChange:(NSNotification *)note {
    (void)note;
    [self refresh];
}

- (void)setSharedMenu:(NSMenu *)sharedMenu {
    _sharedMenu = sharedMenu;
    if (self.statusItem) {
        self.statusItem.menu = sharedMenu;
    }
}

- (NSArray<MLCountdownItem *> *)menuBarCandidatesAt:(NSDate *)now {
    NSMutableArray<MLCountdownItem *> *out = [NSMutableArray array];
    for (MLCountdownItem *item in self.store.items) {
        if ([item isMenuBarActiveAtDate:now]) {
            [out addObject:item];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(MLCountdownItem *a, MLCountdownItem *b) {
        return [a.dueAt compare:b.dueAt];
    }];
    if (out.count > MLCountdownMaxMenuBarItems) {
        return [out subarrayWithRange:NSMakeRange(0, MLCountdownMaxMenuBarItems)];
    }
    return out;
}

- (void)ensureStatusItem {
    if (self.statusItem) {
        return;
    }
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    if (button) {
        button.title = @"";
        button.image = nil;
        button.imagePosition = NSNoImage;
        button.font = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightRegular];
    }
    self.statusItem.menu = self.sharedMenu;
}

- (void)removeStatusItem {
    if (self.statusItem) {
        [[NSStatusBar systemStatusBar] removeStatusItem:self.statusItem];
        self.statusItem = nil;
    }
}

- (void)refresh {
    if (!self.running) {
        return;
    }
    NSDate *now = [NSDate date];
    NSArray<MLCountdownItem *> *items = [self menuBarCandidatesAt:now];
    if (items.count == 0) {
        self.lastTitle = @"";
        [self removeStatusItem];
        return;
    }

    [self ensureStatusItem];
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableArray<NSString *> *tips = [NSMutableArray arrayWithCapacity:items.count];
    for (MLCountdownItem *item in items) {
        [parts addObject:[MLCountdownFormatter menuBarFragmentForItem:item atDate:now maxNameLen:8]];
        [tips addObject:[MLCountdownFormatter dueTooltipForItem:item]];
    }
    NSString *title = [parts componentsJoinedByString:@" · "];
    /* Soft cap length so the bar does not explode. */
    if (title.length > 48) {
        title = [[title substringToIndex:47] stringByAppendingString:@"…"];
    }
    NSStatusBarButton *button = self.statusItem.button;
    if (button && ![title isEqualToString:self.lastTitle]) {
        self.lastTitle = title;
        button.title = title;
    }
    if (button) {
        button.toolTip = [tips componentsJoinedByString:@"\n"];
    }
    self.statusItem.menu = self.sharedMenu;
}

- (void)scheduleMinuteTimer {
    [self.timer invalidate];
    self.timer = nil;

    NSDate *now = [NSDate date];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *dc = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                           NSCalendarUnitHour | NSCalendarUnitMinute
                                  fromDate:now];
    dc.second = 0;
    NSDate *thisMinute = [cal dateFromComponents:dc];
    NSDate *nextMinute = [cal dateByAddingUnit:NSCalendarUnitMinute value:1 toDate:thisMinute options:0];
    NSTimeInterval delay = [nextMinute timeIntervalSinceDate:now];
    if (delay < 0.5) {
        delay += 60.0;
    }

    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:delay
                                        repeats:NO
                                          block:^(__unused NSTimer *t) {
                                              __strong typeof(weakSelf) self = weakSelf;
                                              if (!self || !self.running) {
                                                  return;
                                              }
                                              [self refresh];
                                              [self.timer invalidate];
                                              self.timer = [NSTimer scheduledTimerWithTimeInterval:60.0
                                                                                           repeats:YES
                                                                                             block:^(__unused NSTimer *t2) {
                                                                                                 [weakSelf refresh];
                                                                                             }];
                                              [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
                                          }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}

@end
