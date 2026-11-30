#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const MLCountdownDidChangeNotification;

FOUNDATION_EXPORT const NSUInteger MLCountdownMaxItems;         /* 20 */
FOUNDATION_EXPORT const NSUInteger MLCountdownMaxMenuBarItems; /* 5 */

/** repeat JSON values: none|daily|weekly|monthly|yearly|weekdays */
typedef NSString *MLCountdownRepeatRule NS_TYPED_ENUM;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatNone;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatDaily;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatWeekly;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatMonthly;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatYearly;
FOUNDATION_EXPORT MLCountdownRepeatRule const MLCountdownRepeatWeekdays;

@interface MLCountdownItem : NSObject <NSCopying>

@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSDate *dueAt;
@property (nonatomic, copy) NSString *timeZone; /* e.g. Asia/Shanghai */
@property (nonatomic, copy) MLCountdownRepeatRule repeatRule;
@property (nonatomic, assign) BOOL showInMenuBar;
/**
 * Only show on menu bar when remaining time ≤ this many seconds.
 * 0 = always (while showInMenuBar && not expired).
 */
@property (nonatomic, assign) NSTimeInterval menuBarLeadSeconds;
@property (nonatomic, strong) NSDate *createdAt;
@property (nonatomic, strong) NSDate *updatedAt;
/** Last dueAt for which a notification was posted; nil if never. */
@property (nonatomic, strong, nullable) NSDate *lastNotifiedDueAt;

+ (instancetype)itemWithTitle:(NSString *)title dueAt:(NSDate *)dueAt;

/** Non-recurring and now >= dueAt. */
- (BOOL)isExpiredAtDate:(NSDate *)now;

/** Eligible for menu-bar merge (showInMenuBar && !expired && within lead window). */
- (BOOL)isMenuBarActiveAtDate:(NSDate *)now;

- (nullable NSDictionary *)JSONDictionary;
+ (nullable instancetype)itemFromJSONDictionary:(NSDictionary *)dict;

@end

@interface MLCountdownStore : NSObject

@property (nonatomic, copy, readonly) NSArray<MLCountdownItem *> *items;

+ (NSURL *)countdownsFileURL;

- (instancetype)init;

- (BOOL)loadFromDisk;
- (BOOL)saveToDisk;
- (void)scheduleSave;

- (nullable MLCountdownItem *)itemWithId:(NSString *)itemId;

/** Insert copy; assigns id/timestamps if missing. NO if over limits or invalid. */
- (BOOL)addItem:(MLCountdownItem *)item;

/** Replace existing by id. NO if missing, invalid, or menubar cap exceeded. */
- (BOOL)updateItem:(MLCountdownItem *)item;

- (BOOL)removeItemWithId:(NSString *)itemId;

/** Count of showInMenuBar && !expired at `now` (default now if nil). */
- (NSUInteger)menuBarActiveCountAtDate:(nullable NSDate *)now;

@end

NS_ASSUME_NONNULL_END
