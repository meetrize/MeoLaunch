#import "MLCountdownFormatter.h"

#import "MLCountdownStore.h"
#import "MLStrings.h"

@implementation MLCountdownFormatter

+ (NSTimeZone *)timeZoneForItem:(MLCountdownItem *)item {
    if (item.timeZone.length > 0) {
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:item.timeZone];
        if (tz) {
            return tz;
        }
    }
    return [NSTimeZone localTimeZone];
}

+ (NSString *)remainingStringForItem:(MLCountdownItem *)item atDate:(NSDate *)now {
    if (!item.dueAt || !now) {
        return @"—";
    }
    if ([item isExpiredAtDate:now]) {
        return [MLStrings t:@"countdown.remaining.expired"];
    }
    NSTimeInterval sec = [item.dueAt timeIntervalSinceDate:now];
    if (sec < 0) {
        /* Recurring still past before roll — treat as expired display. */
        return [MLStrings t:@"countdown.remaining.expired"];
    }
    NSInteger totalMin = (NSInteger)(sec / 60.0);
    if (totalMin < 1) {
        totalMin = 0;
    }
    NSInteger days = totalMin / (60 * 24);
    NSInteger hours = (totalMin / 60) % 24;
    NSInteger mins = totalMin % 60;

    if (days >= 1) {
        return [NSString stringWithFormat:[MLStrings t:@"countdown.remaining.days_hm"],
                                         (long)days,
                                         (long)hours,
                                         (long)mins];
    }
    if (hours >= 1 || totalMin >= 60) {
        return [NSString stringWithFormat:@"%ld:%02ld", (long)hours, (long)mins];
    }
    return [NSString stringWithFormat:@"0:%02ld", (long)mins];
}

+ (NSString *)dueTooltipForItem:(MLCountdownItem *)item {
    if (!item.dueAt) {
        return item.title ?: @"";
    }
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateStyle = NSDateFormatterMediumStyle;
        fmt.timeStyle = NSDateFormatterShortStyle;
    });
    fmt.timeZone = [self timeZoneForItem:item];
    fmt.locale = [NSLocale currentLocale];
    NSString *when = [fmt stringFromDate:item.dueAt] ?: @"";
    NSString *name = item.title.length > 0 ? item.title : @"—";
    return [NSString stringWithFormat:@"%@ · %@", name, when];
}

+ (NSString *)truncateName:(NSString *)name maxLen:(NSUInteger)maxLen {
    if (name.length <= maxLen) {
        return name;
    }
    if (maxLen < 2) {
        return name;
    }
    return [[name substringToIndex:maxLen - 1] stringByAppendingString:@"…"];
}

+ (NSString *)menuBarFragmentForItem:(MLCountdownItem *)item
                              atDate:(NSDate *)now
                         maxNameLen:(NSUInteger)maxNameLen {
    NSString *name = [self truncateName:item.title ?: @"" maxLen:maxNameLen];
    NSString *rem = [self remainingStringForItem:item atDate:now];
    if (name.length == 0) {
        return rem;
    }
    return [NSString stringWithFormat:@"%@ %@", name, rem];
}

@end
