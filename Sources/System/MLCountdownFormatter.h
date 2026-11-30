#import <Foundation/Foundation.h>

@class MLCountdownItem;

NS_ASSUME_NONNULL_BEGIN

@interface MLCountdownFormatter : NSObject

/** Remaining text e.g. `3天 12:05` / `0:45` / localized “Expired”. */
+ (NSString *)remainingStringForItem:(MLCountdownItem *)item atDate:(NSDate *)now;

/** Full due datetime for tooltips. */
+ (NSString *)dueTooltipForItem:(MLCountdownItem *)item;

/** Menu-bar short title (truncated name + remaining). */
+ (NSString *)menuBarFragmentForItem:(MLCountdownItem *)item
                              atDate:(NSDate *)now
                         maxNameLen:(NSUInteger)maxNameLen;

@end

NS_ASSUME_NONNULL_END
