#import "MLRecentAppsStore.h"

#import "MLDebouncedSave.h"

NSNotificationName const MLRecentAppsDidChangeNotification = @"MLRecentAppsDidChangeNotification";

@interface MLRecentAppsStore ()
@property (nonatomic, strong) NSMutableArray<NSString *> *ordered;
@property (nonatomic, strong) MLDebouncedSave *saveDebouncer;
@end

@implementation MLRecentAppsStore

+ (NSURL *)recentAppsFileURL {
    NSString *override = NSProcessInfo.processInfo.environment[@"MEOLAUNCH_RECENT_APPS_PATH"];
    if (override.length > 0) {
        return [NSURL fileURLWithPath:override];
    }
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                    inDomains:NSUserDomainMask];
    NSURL *base = urls.firstObject;
    return [base URLByAppendingPathComponent:@"meoLaunch/recent_apps.json"];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _ordered = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [_saveDebouncer cancel];
}

- (NSArray<NSString *> *)paths {
    return [self.ordered copy];
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:MLRecentAppsDidChangeNotification
                                                        object:self];
}

- (NSString *)standardizedPath:(NSString *)path {
    if (path.length == 0) {
        return nil;
    }
    return path.stringByStandardizingPath;
}

- (BOOL)loadFromDisk {
    NSURL *url = [[self class] recentAppsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:url.path]) {
        return NO;
    }

    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] recent apps read failed: %@", err);
        return NO;
    }

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![json isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[MeoLaunch] recent apps corrupt, ignoring: %@", err);
        return NO;
    }

    NSArray *arr = ((NSDictionary *)json)[@"paths"];
    [self.ordered removeAllObjects];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id item in arr) {
            if (![item isKindOfClass:[NSString class]]) {
                continue;
            }
            NSString *path = [self standardizedPath:(NSString *)item];
            if (path.length == 0 || [self.ordered containsObject:path]) {
                continue;
            }
            [self.ordered addObject:path];
        }
    }
    NSLog(@"[MeoLaunch] recent apps loaded %@ (%lu)", url.path, (unsigned long)self.ordered.count);
    return YES;
}

- (BOOL)saveToDisk {
    NSURL *url = [[self class] recentAppsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:[url URLByDeletingLastPathComponent]
      withIntermediateDirectories:YES
                       attributes:nil
                            error:&err]) {
        NSLog(@"[MeoLaunch] recent apps dir failed: %@", err);
        return NO;
    }

    NSDictionary *doc = @{
        @"version" : @1,
        @"paths" : [self.ordered copy],
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:doc
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] recent apps encode failed: %@", err);
        return NO;
    }
    if (![data writeToURL:url options:NSDataWritingAtomic error:&err]) {
        NSLog(@"[MeoLaunch] recent apps write failed: %@", err);
        return NO;
    }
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

- (BOOL)recordPath:(NSString *)path maxCount:(NSUInteger)maxCount {
    NSString *std = [self standardizedPath:path];
    if (std.length == 0) {
        return NO;
    }
    if (maxCount < 1) {
        maxCount = 1;
    }
    if (maxCount > 40) {
        maxCount = 40;
    }

    NSUInteger existing = [self.ordered indexOfObject:std];
    BOOL changed = NO;
    if (existing == 0 && self.ordered.count > 0) {
        /* Already most recent — still trim if max shrunk. */
    } else if (existing != NSNotFound) {
        [self.ordered removeObjectAtIndex:existing];
        [self.ordered insertObject:std atIndex:0];
        changed = YES;
    } else {
        [self.ordered insertObject:std atIndex:0];
        changed = YES;
    }

    while (self.ordered.count > maxCount) {
        [self.ordered removeLastObject];
        changed = YES;
    }

    if (changed) {
        [self notifyChanged];
        [self scheduleSave];
    }
    return changed;
}

- (BOOL)pruneMissingApps {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableIndexSet *dead = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < self.ordered.count; i++) {
        NSString *path = self.ordered[i];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) {
            [dead addIndex:i];
            continue;
        }
        if (![path.pathExtension.lowercaseString isEqualToString:@"app"]) {
            [dead addIndex:i];
        }
    }
    if (dead.count == 0) {
        return NO;
    }
    [self.ordered removeObjectsAtIndexes:dead];
    [self notifyChanged];
    [self scheduleSave];
    return YES;
}

- (BOOL)removePath:(NSString *)path {
    NSString *std = [self standardizedPath:path];
    if (std.length == 0) {
        return NO;
    }
    NSUInteger idx = [self.ordered indexOfObject:std];
    if (idx == NSNotFound) {
        return NO;
    }
    [self.ordered removeObjectAtIndex:idx];
    [self notifyChanged];
    [self scheduleSave];
    return YES;
}

- (BOOL)trimToMaxCount:(NSUInteger)maxCount {
    if (maxCount < 1) {
        maxCount = 1;
    }
    if (maxCount > 40) {
        maxCount = 40;
    }
    if (self.ordered.count <= maxCount) {
        return NO;
    }
    while (self.ordered.count > maxCount) {
        [self.ordered removeLastObject];
    }
    [self notifyChanged];
    [self scheduleSave];
    return YES;
}

- (void)clearAll {
    if (self.ordered.count == 0) {
        return;
    }
    [self.ordered removeAllObjects];
    [self notifyChanged];
    [self scheduleSave];
}

@end
