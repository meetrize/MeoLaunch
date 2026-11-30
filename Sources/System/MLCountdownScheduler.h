#import <Foundation/Foundation.h>

@class MLCountdownStore;
@class MLCountdownItem;

NS_ASSUME_NONNULL_BEGIN

/**
 * Due-date roll + wake catch-up (doc/25-menubar-countdown.md §3.4).
 * Real UN notifications are C5; use onNeedsNotify as stub/hook.
 */
@interface MLCountdownScheduler : NSObject

@property (nonatomic, weak) MLCountdownStore *store;

/** Fired on main queue when an occurrence is due and not yet recorded as notified. */
@property (nonatomic, copy, nullable) void (^onNeedsNotify)(MLCountdownItem *item, NSDate *occurrenceDueAt);

- (instancetype)initWithStore:(MLCountdownStore *)store;

/** Scan all items: notify hook + roll recurring dueAt past `now`. */
- (NSUInteger)processDueEvents;
- (NSUInteger)processDueEventsAtDate:(NSDate *)now;

/** Start DidWake + store-change observers. */
- (void)start;
- (void)stop;

/**
 * Advance `due` by one period. weekdays skips Sat/Sun.
 * Returns nil if rule is none or calendar fails.
 */
+ (nullable NSDate *)dateByAddingOnePeriodToDate:(NSDate *)due
                                            rule:(NSString *)repeatRule
                                        timeZone:(NSString *)timeZoneName;

/**
 * Repeatedly add periods until result > now. If due already > now, returns due.
 * none → returns due unchanged.
 */
+ (NSDate *)rollDueDate:(NSDate *)due
                   rule:(NSString *)repeatRule
               timeZone:(NSString *)timeZoneName
                    now:(NSDate *)now;

@end

NS_ASSUME_NONNULL_END
