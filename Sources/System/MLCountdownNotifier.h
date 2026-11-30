#import <Foundation/Foundation.h>

@class MLCountdownStore;
@class MLCountdownItem;

NS_ASSUME_NONNULL_BEGIN

/** UNUserNotificationCenter wrapper for countdown due events (doc/25 §2.4). */
@interface MLCountdownNotifier : NSObject

- (instancetype)initWithStore:(MLCountdownStore *)store;

/** Request alert+sound auth once; safe to call repeatedly. */
- (void)requestAuthorizationIfNeeded;

/**
 * Post a banner for this occurrence and persist lastNotifiedDueAt.
 * No-ops if already notified for the same dueAt.
 */
- (void)notifyItem:(MLCountdownItem *)item occurrenceDueAt:(NSDate *)occurrenceDueAt;

@end

NS_ASSUME_NONNULL_END
