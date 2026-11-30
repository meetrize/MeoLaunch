#import "MLCountdownStore.h"

#import "MLDebouncedSave.h"

NSNotificationName const MLCountdownDidChangeNotification = @"MLCountdownDidChangeNotification";

const NSUInteger MLCountdownMaxItems = 20;
const NSUInteger MLCountdownMaxMenuBarItems = 5;

MLCountdownRepeatRule const MLCountdownRepeatNone = @"none";
MLCountdownRepeatRule const MLCountdownRepeatDaily = @"daily";
MLCountdownRepeatRule const MLCountdownRepeatWeekly = @"weekly";
MLCountdownRepeatRule const MLCountdownRepeatMonthly = @"monthly";
MLCountdownRepeatRule const MLCountdownRepeatYearly = @"yearly";
MLCountdownRepeatRule const MLCountdownRepeatWeekdays = @"weekdays";

static NSISO8601DateFormatter *MLCountdownISOFormatter(void) {
    static NSISO8601DateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSISO8601DateFormatter alloc] init];
        fmt.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    return fmt;
}

static NSString *MLCountdownISOStringFromDate(NSDate *date) {
    if (!date) {
        return nil;
    }
    return [MLCountdownISOFormatter() stringFromDate:date];
}

static NSDate *MLCountdownDateFromISOString(id value) {
    if (![value isKindOfClass:[NSString class]] || [(NSString *)value length] == 0) {
        return nil;
    }
    NSDate *d = [MLCountdownISOFormatter() dateFromString:(NSString *)value];
    if (d) {
        return d;
    }
    /* Fallback with fractional seconds. */
    static NSISO8601DateFormatter *frac;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        frac = [[NSISO8601DateFormatter alloc] init];
        frac.formatOptions =
            NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    });
    return [frac dateFromString:(NSString *)value];
}

static BOOL MLCountdownRepeatIsValid(NSString *rule) {
    return [rule isEqualToString:MLCountdownRepeatNone] ||
           [rule isEqualToString:MLCountdownRepeatDaily] ||
           [rule isEqualToString:MLCountdownRepeatWeekly] ||
           [rule isEqualToString:MLCountdownRepeatMonthly] ||
           [rule isEqualToString:MLCountdownRepeatYearly] ||
           [rule isEqualToString:MLCountdownRepeatWeekdays];
}

@implementation MLCountdownItem

+ (instancetype)itemWithTitle:(NSString *)title dueAt:(NSDate *)dueAt {
    MLCountdownItem *item = [[MLCountdownItem alloc] init];
    item.itemId = [[NSUUID UUID] UUIDString];
    item.title = title ?: @"";
    item.dueAt = dueAt ?: [NSDate date];
    item.timeZone = [NSTimeZone localTimeZone].name;
    item.repeatRule = MLCountdownRepeatNone;
    item.showInMenuBar = YES;
    item.menuBarLeadSeconds = 0;
    NSDate *now = [NSDate date];
    item.createdAt = now;
    item.updatedAt = now;
    item.lastNotifiedDueAt = nil;
    return item;
}

- (instancetype)copyWithZone:(NSZone *)zone {
    (void)zone;
    MLCountdownItem *c = [[MLCountdownItem alloc] init];
    c.itemId = self.itemId;
    c.title = self.title;
    c.dueAt = self.dueAt;
    c.timeZone = self.timeZone;
    c.repeatRule = self.repeatRule;
    c.showInMenuBar = self.showInMenuBar;
    c.menuBarLeadSeconds = self.menuBarLeadSeconds;
    c.createdAt = self.createdAt;
    c.updatedAt = self.updatedAt;
    c.lastNotifiedDueAt = self.lastNotifiedDueAt;
    return c;
}

- (BOOL)isExpiredAtDate:(NSDate *)now {
    if (!now || !self.dueAt) {
        return NO;
    }
    if (![self.repeatRule isEqualToString:MLCountdownRepeatNone]) {
        return NO;
    }
    return [now compare:self.dueAt] != NSOrderedAscending;
}

- (BOOL)isMenuBarActiveAtDate:(NSDate *)now {
    if (!self.showInMenuBar || [self isExpiredAtDate:now] || !self.dueAt || !now) {
        return NO;
    }
    if (self.menuBarLeadSeconds <= 0) {
        return YES; /* always while enabled */
    }
    NSTimeInterval remaining = [self.dueAt timeIntervalSinceDate:now];
    /* Within lead window (including overdue recurring before roll). */
    return remaining <= self.menuBarLeadSeconds;
}

- (NSDictionary *)JSONDictionary {
    if (self.itemId.length == 0 || !self.dueAt) {
        return nil;
    }
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"id"] = self.itemId;
    d[@"title"] = self.title ?: @"";
    NSString *due = MLCountdownISOStringFromDate(self.dueAt);
    if (!due) {
        return nil;
    }
    d[@"dueAt"] = due;
    d[@"timeZone"] = self.timeZone.length > 0 ? self.timeZone : [NSTimeZone localTimeZone].name;
    d[@"repeat"] = MLCountdownRepeatIsValid(self.repeatRule) ? self.repeatRule : MLCountdownRepeatNone;
    d[@"showInMenuBar"] = @(self.showInMenuBar);
    NSTimeInterval lead = self.menuBarLeadSeconds;
    if (lead < 0) {
        lead = 0;
    }
    d[@"menuBarLeadSeconds"] = @((NSInteger)llround(lead));
    NSString *created = MLCountdownISOStringFromDate(self.createdAt);
    NSString *updated = MLCountdownISOStringFromDate(self.updatedAt);
    if (created) {
        d[@"createdAt"] = created;
    }
    if (updated) {
        d[@"updatedAt"] = updated;
    }
    if (self.lastNotifiedDueAt) {
        NSString *n = MLCountdownISOStringFromDate(self.lastNotifiedDueAt);
        if (n) {
            d[@"lastNotifiedDueAt"] = n;
        }
    } else {
        d[@"lastNotifiedDueAt"] = [NSNull null];
    }
    return d;
}

+ (instancetype)itemFromJSONDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *itemId = dict[@"id"];
    NSString *title = dict[@"title"];
    NSDate *dueAt = MLCountdownDateFromISOString(dict[@"dueAt"]);
    if (![itemId isKindOfClass:[NSString class]] || itemId.length == 0 || !dueAt) {
        return nil;
    }
    MLCountdownItem *item = [[MLCountdownItem alloc] init];
    item.itemId = itemId;
    item.title = [title isKindOfClass:[NSString class]] ? title : @"";
    item.dueAt = dueAt;
    NSString *tz = dict[@"timeZone"];
    item.timeZone = ([tz isKindOfClass:[NSString class]] && tz.length > 0)
                        ? tz
                        : [NSTimeZone localTimeZone].name;
    NSString *rep = dict[@"repeat"];
    item.repeatRule = ([rep isKindOfClass:[NSString class]] && MLCountdownRepeatIsValid(rep))
                          ? rep
                          : MLCountdownRepeatNone;
    id show = dict[@"showInMenuBar"];
    item.showInMenuBar = [show respondsToSelector:@selector(boolValue)] ? [show boolValue] : NO;
    id lead = dict[@"menuBarLeadSeconds"];
    if ([lead respondsToSelector:@selector(doubleValue)]) {
        NSTimeInterval v = [lead doubleValue];
        item.menuBarLeadSeconds = v > 0 ? v : 0;
    } else {
        item.menuBarLeadSeconds = 0;
    }
    item.createdAt = MLCountdownDateFromISOString(dict[@"createdAt"]) ?: dueAt;
    item.updatedAt = MLCountdownDateFromISOString(dict[@"updatedAt"]) ?: item.createdAt;
    id last = dict[@"lastNotifiedDueAt"];
    if (last == [NSNull null] || last == nil) {
        item.lastNotifiedDueAt = nil;
    } else {
        item.lastNotifiedDueAt = MLCountdownDateFromISOString(last);
    }
    return item;
}

@end

@interface MLCountdownStore ()
@property (nonatomic, strong) NSMutableArray<MLCountdownItem *> *mutableItems;
@property (nonatomic, strong) MLDebouncedSave *saveDebouncer;
@end

@implementation MLCountdownStore

+ (NSURL *)countdownsFileURL {
    NSString *override = NSProcessInfo.processInfo.environment[@"MEOLAUNCH_COUNTDOWNS_PATH"];
    if (override.length > 0) {
        return [NSURL fileURLWithPath:override];
    }
    NSArray<NSURL *> *urls =
        [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                               inDomains:NSUserDomainMask];
    NSURL *base = urls.firstObject;
    return [base URLByAppendingPathComponent:@"meoLaunch/countdowns.json"];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _mutableItems = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [_saveDebouncer cancel];
}

- (NSArray<MLCountdownItem *> *)items {
    NSMutableArray<MLCountdownItem *> *out = [NSMutableArray arrayWithCapacity:self.mutableItems.count];
    for (MLCountdownItem *item in self.mutableItems) {
        [out addObject:[item copy]];
    }
    return out;
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:MLCountdownDidChangeNotification
                                                        object:self];
}

- (MLCountdownItem *)itemWithId:(NSString *)itemId {
    if (itemId.length == 0) {
        return nil;
    }
    for (MLCountdownItem *item in self.mutableItems) {
        if ([item.itemId isEqualToString:itemId]) {
            return [item copy];
        }
    }
    return nil;
}

- (NSUInteger)indexOfItemId:(NSString *)itemId {
    for (NSUInteger i = 0; i < self.mutableItems.count; i++) {
        if ([self.mutableItems[i].itemId isEqualToString:itemId]) {
            return i;
        }
    }
    return NSNotFound;
}

- (NSUInteger)menuBarActiveCountAtDate:(NSDate *)now {
    NSDate *t = now ?: [NSDate date];
    NSUInteger n = 0;
    for (MLCountdownItem *item in self.mutableItems) {
        if ([item isMenuBarActiveAtDate:t]) {
            n++;
        }
    }
    return n;
}

- (BOOL)itemIsValidForPersist:(MLCountdownItem *)item {
    if (!item || item.itemId.length == 0) {
        return NO;
    }
    NSString *title = [item.title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (title.length == 0 || !item.dueAt) {
        return NO;
    }
    if (!MLCountdownRepeatIsValid(item.repeatRule)) {
        return NO;
    }
    if (item.timeZone.length == 0) {
        return NO;
    }
    return YES;
}

/**
 * Projected menubar-active count if `candidate` is inserted or replaces `excludingId`.
 * Returns YES if within MLCountdownMaxMenuBarItems.
 */
- (BOOL)menuBarCapAllowsCandidate:(MLCountdownItem *)candidate
                      excludingId:(NSString *)excludingId
                              now:(NSDate *)now {
    if (![candidate isMenuBarActiveAtDate:now]) {
        return YES;
    }
    NSUInteger n = 0;
    for (MLCountdownItem *item in self.mutableItems) {
        if (excludingId.length > 0 && [item.itemId isEqualToString:excludingId]) {
            continue;
        }
        if ([item isMenuBarActiveAtDate:now]) {
            n++;
        }
    }
    return (n + 1) <= MLCountdownMaxMenuBarItems;
}

- (BOOL)loadFromDisk {
    NSURL *url = [[self class] countdownsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:url.path]) {
        [self.mutableItems removeAllObjects];
        return NO;
    }

    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] countdowns read failed: %@", err);
        [self.mutableItems removeAllObjects];
        return NO;
    }

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![json isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[MeoLaunch] countdowns corrupt, ignoring: %@", err);
        [self.mutableItems removeAllObjects];
        return NO;
    }

    NSArray *arr = ((NSDictionary *)json)[@"items"];
    [self.mutableItems removeAllObjects];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id raw in arr) {
            if (![raw isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            MLCountdownItem *item = [MLCountdownItem itemFromJSONDictionary:(NSDictionary *)raw];
            if (!item) {
                continue;
            }
            if (self.mutableItems.count >= MLCountdownMaxItems) {
                break;
            }
            /* Dedupe by id. */
            if ([self indexOfItemId:item.itemId] != NSNotFound) {
                continue;
            }
            [self.mutableItems addObject:item];
        }
    }
    /* Soft-enforce menubar cap after load: turn off extras (keep earliest dueAt). */
    [self enforceMenuBarCapAfterLoad];
    NSLog(@"[MeoLaunch] countdowns loaded %@ (%lu)", url.path, (unsigned long)self.mutableItems.count);
    return YES;
}

- (void)enforceMenuBarCapAfterLoad {
    NSDate *now = [NSDate date];
    NSMutableArray<MLCountdownItem *> *active = [NSMutableArray array];
    for (MLCountdownItem *item in self.mutableItems) {
        if ([item isMenuBarActiveAtDate:now]) {
            [active addObject:item];
        }
    }
    if (active.count <= MLCountdownMaxMenuBarItems) {
        return;
    }
    [active sortUsingComparator:^NSComparisonResult(MLCountdownItem *a, MLCountdownItem *b) {
        return [a.dueAt compare:b.dueAt];
    }];
    for (NSUInteger i = MLCountdownMaxMenuBarItems; i < active.count; i++) {
        active[i].showInMenuBar = NO;
    }
}

- (BOOL)saveToDisk {
    NSURL *url = [[self class] countdownsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:[url URLByDeletingLastPathComponent]
      withIntermediateDirectories:YES
                       attributes:nil
                            error:&err]) {
        NSLog(@"[MeoLaunch] countdowns dir failed: %@", err);
        return NO;
    }

    NSMutableArray *jsonItems = [NSMutableArray arrayWithCapacity:self.mutableItems.count];
    for (MLCountdownItem *item in self.mutableItems) {
        NSDictionary *d = [item JSONDictionary];
        if (d) {
            [jsonItems addObject:d];
        }
    }
    NSDictionary *doc = @{
        @"version" : @1,
        @"items" : jsonItems,
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:doc
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] countdowns encode failed: %@", err);
        return NO;
    }
    if (![data writeToURL:url options:NSDataWritingAtomic error:&err]) {
        NSLog(@"[MeoLaunch] countdowns write failed: %@", err);
        return NO;
    }
    NSLog(@"[MeoLaunch] countdowns saved %@ (%lu)", url.path, (unsigned long)self.mutableItems.count);
    return YES;
}

- (MLDebouncedSave *)saveDebouncer {
    if (!_saveDebouncer) {
        __weak typeof(self) weakSelf = self;
        _saveDebouncer = [[MLDebouncedSave alloc] initWithAction:^{
            [weakSelf saveToDisk];
        }];
    }
    return _saveDebouncer;
}

- (void)scheduleSave {
    [self.saveDebouncer schedule];
}

- (BOOL)addItem:(MLCountdownItem *)item {
    if (![self itemIsValidForPersist:item]) {
        return NO;
    }
    if (self.mutableItems.count >= MLCountdownMaxItems) {
        return NO;
    }
    NSDate *now = [NSDate date];
    MLCountdownItem *copy = [item copy];
    if (copy.itemId.length == 0) {
        copy.itemId = [[NSUUID UUID] UUIDString];
    }
    if ([self indexOfItemId:copy.itemId] != NSNotFound) {
        return NO;
    }
    NSString *trimmed =
        [copy.title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > 40) {
        trimmed = [trimmed substringToIndex:40];
    }
    copy.title = trimmed;
    if (copy.timeZone.length == 0) {
        copy.timeZone = [NSTimeZone localTimeZone].name;
    }
    if (!copy.createdAt) {
        copy.createdAt = now;
    }
    copy.updatedAt = now;

    if (![self menuBarCapAllowsCandidate:copy excludingId:nil now:now]) {
        return NO;
    }

    [self.mutableItems addObject:copy];
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

- (BOOL)updateItem:(MLCountdownItem *)item {
    if (![self itemIsValidForPersist:item]) {
        return NO;
    }
    NSUInteger idx = [self indexOfItemId:item.itemId];
    if (idx == NSNotFound) {
        return NO;
    }
    NSDate *now = [NSDate date];
    MLCountdownItem *copy = [item copy];
    NSString *trimmed =
        [copy.title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > 40) {
        trimmed = [trimmed substringToIndex:40];
    }
    copy.title = trimmed;
    if (copy.timeZone.length == 0) {
        copy.timeZone = [NSTimeZone localTimeZone].name;
    }
    copy.updatedAt = now;

    if (![self menuBarCapAllowsCandidate:copy excludingId:copy.itemId now:now]) {
        return NO;
    }

    self.mutableItems[idx] = copy;
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

- (BOOL)removeItemWithId:(NSString *)itemId {
    if (itemId.length == 0) {
        return NO;
    }
    NSUInteger idx = [self indexOfItemId:itemId];
    if (idx == NSNotFound) {
        return NO;
    }
    [self.mutableItems removeObjectAtIndex:idx];
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

@end
