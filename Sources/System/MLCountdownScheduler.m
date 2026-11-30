#import "MLCountdownScheduler.h"

#import "MLCountdownStore.h"

#import <AppKit/AppKit.h>

@interface MLCountdownScheduler ()
@property (nonatomic, assign, getter=isRunning) BOOL running;
@property (nonatomic, assign) BOOL processing;
@property (nonatomic, strong, nullable) NSTimer *minuteTimer;
@end

@implementation MLCountdownScheduler

- (instancetype)initWithStore:(MLCountdownStore *)store {
    self = [super init];
    if (self) {
        _store = store;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)start {
    if (self.running) {
        return;
    }
    self.running = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self
           selector:@selector(workspaceDidWake:)
               name:NSWorkspaceDidWakeNotification
             object:nil];
    [nc addObserver:self
           selector:@selector(countdownsDidChange:)
               name:MLCountdownDidChangeNotification
             object:self.store];
    [self scheduleMinuteTimer];
}

- (void)stop {
    if (!self.running) {
        return;
    }
    self.running = NO;
    [self.minuteTimer invalidate];
    self.minuteTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)scheduleMinuteTimer {
    [self.minuteTimer invalidate];
    __weak typeof(self) weakSelf = self;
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
    self.minuteTimer = [NSTimer timerWithTimeInterval:delay
                                              repeats:NO
                                                block:^(__unused NSTimer *t) {
                                                    __strong typeof(weakSelf) self = weakSelf;
                                                    if (!self.running) {
                                                        return;
                                                    }
                                                    [self processDueEvents];
                                                    [self.minuteTimer invalidate];
                                                    self.minuteTimer =
                                                        [NSTimer scheduledTimerWithTimeInterval:60.0
                                                                                         repeats:YES
                                                                                           block:^(__unused NSTimer *t2) {
                                                                                               [weakSelf processDueEvents];
                                                                                           }];
                                                    [[NSRunLoop mainRunLoop] addTimer:self.minuteTimer
                                                                              forMode:NSRunLoopCommonModes];
                                                }];
    [[NSRunLoop mainRunLoop] addTimer:self.minuteTimer forMode:NSRunLoopCommonModes];
}

- (void)workspaceDidWake:(NSNotification *)note {
    (void)note;
    [self processDueEvents];
}

- (void)countdownsDidChange:(NSNotification *)note {
    (void)note;
    /* Defer so we don't re-enter while Store is still notifying from our own update. */
    dispatch_async(dispatch_get_main_queue(), ^{
        [self processDueEvents];
    });
}

- (NSUInteger)processDueEvents {
    return [self processDueEventsAtDate:[NSDate date]];
}

- (NSUInteger)processDueEventsAtDate:(NSDate *)now {
    MLCountdownStore *store = self.store;
    if (!store || !now || self.processing) {
        return 0;
    }
    self.processing = YES;

    NSUInteger changed = 0;
    NSArray<MLCountdownItem *> *snapshot = store.items;
    for (MLCountdownItem *item in snapshot) {
        if (!item.dueAt) {
            continue;
        }
        if ([now compare:item.dueAt] == NSOrderedAscending) {
            continue; /* still in the future */
        }

        NSDate *occurrence = item.dueAt;
        BOOL alreadyNotified = item.lastNotifiedDueAt &&
                               fabs(item.lastNotifiedDueAt.timeIntervalSince1970 -
                                    occurrence.timeIntervalSince1970) < 0.5;
        if (!alreadyNotified && self.onNeedsNotify) {
            /* C5: post UNUserNotification then persist lastNotifiedDueAt.
               Hook must not call processDueEvents synchronously. */
            self.onNeedsNotify(item, occurrence);
        }

        if ([item.repeatRule isEqualToString:MLCountdownRepeatNone]) {
            continue; /* keep dueAt; UI shows expired */
        }

        /* Re-fetch so lastNotifiedDueAt from notifier is not wiped by roll. */
        MLCountdownItem *fresh = [store itemWithId:item.itemId] ?: item;

        NSDate *rolled = [[self class] rollDueDate:occurrence
                                              rule:fresh.repeatRule
                                          timeZone:fresh.timeZone
                                               now:now];
        if (!rolled || [rolled isEqualToDate:occurrence]) {
            continue;
        }

        MLCountdownItem *updated = [fresh copy];
        updated.dueAt = rolled;
        updated.updatedAt = now;
        if ([store updateItem:updated]) {
            changed++;
        }
    }
    self.processing = NO;
    return changed;
}

+ (NSTimeZone *)timeZoneWithNameOrLocal:(NSString *)name {
    if (name.length > 0) {
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:name];
        if (tz) {
            return tz;
        }
    }
    return [NSTimeZone localTimeZone];
}

+ (NSCalendar *)calendarForTimeZone:(NSString *)timeZoneName {
    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [self timeZoneWithNameOrLocal:timeZoneName];
    return cal;
}

+ (NSDate *)dateByAddingOnePeriodToDate:(NSDate *)due
                                   rule:(NSString *)repeatRule
                               timeZone:(NSString *)timeZoneName {
    if (!due || [repeatRule isEqualToString:MLCountdownRepeatNone]) {
        return nil;
    }
    NSCalendar *cal = [self calendarForTimeZone:timeZoneName];
    NSDate *next = nil;

    if ([repeatRule isEqualToString:MLCountdownRepeatDaily]) {
        next = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:due options:0];
    } else if ([repeatRule isEqualToString:MLCountdownRepeatWeekly]) {
        next = [cal dateByAddingUnit:NSCalendarUnitDay value:7 toDate:due options:0];
    } else if ([repeatRule isEqualToString:MLCountdownRepeatMonthly]) {
        next = [cal dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:due options:0];
    } else if ([repeatRule isEqualToString:MLCountdownRepeatYearly]) {
        next = [cal dateByAddingUnit:NSCalendarUnitYear value:1 toDate:due options:0];
    } else if ([repeatRule isEqualToString:MLCountdownRepeatWeekdays]) {
        next = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:due options:0];
        /* Skip Saturday (7) / Sunday (1) — Gregorian weekday. */
        for (NSUInteger guard = 0; next && guard < 8; guard++) {
            NSInteger weekday = [cal component:NSCalendarUnitWeekday fromDate:next];
            if (weekday != 1 && weekday != 7) {
                break;
            }
            next = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:next options:0];
        }
    } else {
        return nil;
    }
    return next;
}

+ (NSDate *)rollDueDate:(NSDate *)due
                   rule:(NSString *)repeatRule
               timeZone:(NSString *)timeZoneName
                    now:(NSDate *)now {
    if (!due || !now) {
        return due;
    }
    if ([repeatRule isEqualToString:MLCountdownRepeatNone]) {
        return due;
    }
    NSDate *cursor = due;
    /* If already in the future, keep. */
    if ([cursor compare:now] == NSOrderedDescending) {
        return cursor;
    }
    for (NSUInteger i = 0; i < 10000; i++) {
        NSDate *next = [self dateByAddingOnePeriodToDate:cursor rule:repeatRule timeZone:timeZoneName];
        if (!next || ![next isKindOfClass:[NSDate class]]) {
            break;
        }
        /* Guard against non-progress (should not happen). */
        if ([next compare:cursor] != NSOrderedDescending) {
            break;
        }
        cursor = next;
        if ([cursor compare:now] == NSOrderedDescending) {
            return cursor;
        }
    }
    return cursor;
}

@end
