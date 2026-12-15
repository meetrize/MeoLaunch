#import "MLTaskbarCornerIconStore.h"

#import "MLDebouncedSave.h"
#import "MLHotKeyDisplay.h"
#import "MLHotKeyDisplay.h"

NSNotificationName const MLTaskbarCornerIconsDidChangeNotification =
    @"MLTaskbarCornerIconsDidChangeNotification";

const NSUInteger MLTaskbarCornerIconMaxCount = 8;

static NSString *MLCornerClickModeString(MLTaskbarCornerIconClickMode mode) {
    switch (mode) {
        case MLTaskbarCornerIconClickKeyOnly:
            return @"keyOnly";
        case MLTaskbarCornerIconClickActivateAndKey:
        default:
            return @"activateAndKey";
    }
}

static MLTaskbarCornerIconClickMode MLCornerClickModeFromString(NSString *s) {
    if ([s isKindOfClass:[NSString class]] && [s isEqualToString:@"keyOnly"]) {
        return MLTaskbarCornerIconClickKeyOnly;
    }
    return MLTaskbarCornerIconClickActivateAndKey;
}

@implementation MLTaskbarCornerIcon

+ (instancetype)iconWithAppPath:(NSString *)appPath
                        keyCode:(NSInteger)keyCode
                        command:(BOOL)command
                         option:(BOOL)option
                        control:(BOOL)control
                          shift:(BOOL)shift
                      clickMode:(MLTaskbarCornerIconClickMode)clickMode {
    MLTaskbarCornerIcon *icon = [[MLTaskbarCornerIcon alloc] init];
    icon.itemId = [[NSUUID UUID] UUIDString];
    icon.appPath = appPath.stringByStandardizingPath ?: (appPath ?: @"");
    icon.keyCode = keyCode;
    icon.command = command;
    icon.option = option;
    icon.control = control;
    icon.shift = shift;
    icon.visible = YES;
    icon.clickMode = clickMode;
    return icon;
}

- (instancetype)copyWithZone:(NSZone *)zone {
    (void)zone;
    MLTaskbarCornerIcon *c = [[MLTaskbarCornerIcon alloc] init];
    c.itemId = self.itemId;
    c.appPath = self.appPath;
    c.keyCode = self.keyCode;
    c.command = self.command;
    c.option = self.option;
    c.control = self.control;
    c.shift = self.shift;
    c.visible = self.visible;
    c.clickMode = self.clickMode;
    return c;
}

- (NSString *)displayName {
    NSString *path = self.appPath;
    if (path.length > 0) {
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        NSString *name = bundle.infoDictionary[@"CFBundleDisplayName"];
        if (![name isKindOfClass:[NSString class]] || name.length == 0) {
            name = bundle.infoDictionary[@"CFBundleName"];
        }
        if (![name isKindOfClass:[NSString class]] || name.length == 0) {
            name = path.lastPathComponent.stringByDeletingPathExtension;
        }
        if (name.length > 0) {
            return name;
        }
    }
    return [MLHotKeyDisplay displayStringForKeyCode:self.keyCode
                                            command:self.command
                                             option:self.option
                                            control:self.control
                                              shift:self.shift];
}

- (NSDictionary *)JSONDictionary {
    if (self.itemId.length == 0) {
        return nil;
    }
    if (self.keyCode < 0) {
        return nil;
    }
    if (self.clickMode == MLTaskbarCornerIconClickActivateAndKey && self.appPath.length == 0) {
        return nil;
    }
    return @{
        @"id" : self.itemId,
        @"appPath" : self.appPath ?: @"",
        @"keyCode" : @(self.keyCode),
        @"command" : @(self.command),
        @"option" : @(self.option),
        @"control" : @(self.control),
        @"shift" : @(self.shift),
        @"visible" : @(self.visible),
        @"clickMode" : MLCornerClickModeString(self.clickMode),
    };
}

+ (instancetype)iconFromJSONDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *itemId = dict[@"id"];
    NSString *appPath = dict[@"appPath"];
    if (![itemId isKindOfClass:[NSString class]] || itemId.length == 0) {
        return nil;
    }
    if (appPath != nil && ![appPath isKindOfClass:[NSString class]]) {
        return nil;
    }
    id kc = dict[@"keyCode"];
    if (![kc respondsToSelector:@selector(integerValue)]) {
        return nil;
    }
    NSInteger keyCode = [kc integerValue];
    if (keyCode < 0) {
        return nil;
    }
    MLTaskbarCornerIconClickMode mode = MLCornerClickModeFromString(dict[@"clickMode"]);
    NSString *path = [appPath isKindOfClass:[NSString class]] ? appPath : @"";
    if (mode == MLTaskbarCornerIconClickActivateAndKey && path.length == 0) {
        return nil;
    }
    MLTaskbarCornerIcon *icon = [[MLTaskbarCornerIcon alloc] init];
    icon.itemId = itemId;
    icon.appPath = path.length > 0 ? path.stringByStandardizingPath : @"";
    icon.keyCode = keyCode;
    icon.command = [dict[@"command"] boolValue];
    icon.option = [dict[@"option"] boolValue];
    icon.control = [dict[@"control"] boolValue];
    icon.shift = [dict[@"shift"] boolValue];
    id vis = dict[@"visible"];
    icon.visible = (vis == nil) ? YES : [vis boolValue];
    icon.clickMode = mode;
    return icon;
}

@end

@interface MLTaskbarCornerIconStore ()
@property (nonatomic, strong) NSMutableArray<MLTaskbarCornerIcon *> *mutableIcons;
@property (nonatomic, strong) MLDebouncedSave *saveDebouncer;
@end

@implementation MLTaskbarCornerIconStore

+ (NSURL *)cornerIconsFileURL {
    NSString *override = NSProcessInfo.processInfo.environment[@"MEOLAUNCH_TASKBAR_CORNER_ICONS_PATH"];
    if (override.length > 0) {
        return [NSURL fileURLWithPath:override];
    }
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                    inDomains:NSUserDomainMask];
    NSURL *base = urls.firstObject;
    return [base URLByAppendingPathComponent:@"meoLaunch/taskbar_corner_icons.json"];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _mutableIcons = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [_saveDebouncer cancel];
}

- (NSArray<MLTaskbarCornerIcon *> *)icons {
    NSMutableArray<MLTaskbarCornerIcon *> *out =
        [NSMutableArray arrayWithCapacity:self.mutableIcons.count];
    for (MLTaskbarCornerIcon *icon in self.mutableIcons) {
        [out addObject:[icon copy]];
    }
    return out;
}

- (NSArray<MLTaskbarCornerIcon *> *)visibleIcons {
    NSMutableArray<MLTaskbarCornerIcon *> *out = [NSMutableArray array];
    for (MLTaskbarCornerIcon *icon in self.mutableIcons) {
        if (icon.visible) {
            [out addObject:[icon copy]];
        }
    }
    return out;
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:MLTaskbarCornerIconsDidChangeNotification
                                                        object:self];
}

- (BOOL)iconIsValid:(MLTaskbarCornerIcon *)icon {
    if (!icon || icon.itemId.length == 0) {
        return NO;
    }
    if (icon.keyCode < 0) {
        return NO;
    }
    if (icon.clickMode == MLTaskbarCornerIconClickActivateAndKey && icon.appPath.length == 0) {
        return NO;
    }
    return YES;
}

- (BOOL)loadFromDisk {
    NSURL *url = [[self class] cornerIconsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:url.path]) {
        return NO;
    }

    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] taskbar corner icons read failed: %@", err);
        return NO;
    }

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![json isKindOfClass:[NSDictionary class]]) {
        NSLog(@"[MeoLaunch] taskbar corner icons corrupt, ignoring: %@", err);
        return NO;
    }

    NSArray *arr = ((NSDictionary *)json)[@"icons"];
    [self.mutableIcons removeAllObjects];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id raw in arr) {
            if (self.mutableIcons.count >= MLTaskbarCornerIconMaxCount) {
                break;
            }
            MLTaskbarCornerIcon *icon = [MLTaskbarCornerIcon iconFromJSONDictionary:raw];
            if (icon && [self iconIsValid:icon]) {
                [self.mutableIcons addObject:icon];
            }
        }
    }
    NSLog(@"[MeoLaunch] taskbar corner icons loaded %@ (%lu)",
          url.path,
          (unsigned long)self.mutableIcons.count);
    return YES;
}

- (BOOL)saveToDisk {
    NSURL *url = [[self class] cornerIconsFileURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:[url URLByDeletingLastPathComponent]
      withIntermediateDirectories:YES
                       attributes:nil
                            error:&err]) {
        NSLog(@"[MeoLaunch] taskbar corner icons dir failed: %@", err);
        return NO;
    }

    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:self.mutableIcons.count];
    for (MLTaskbarCornerIcon *icon in self.mutableIcons) {
        NSDictionary *d = [icon JSONDictionary];
        if (d) {
            [arr addObject:d];
        }
    }
    NSDictionary *doc = @{
        @"version" : @1,
        @"icons" : arr,
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:doc
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data) {
        NSLog(@"[MeoLaunch] taskbar corner icons encode failed: %@", err);
        return NO;
    }
    if (![data writeToURL:url options:NSDataWritingAtomic error:&err]) {
        NSLog(@"[MeoLaunch] taskbar corner icons write failed: %@", err);
        return NO;
    }
    NSLog(@"[MeoLaunch] taskbar corner icons saved %@ (%lu)",
          url.path,
          (unsigned long)self.mutableIcons.count);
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

- (MLTaskbarCornerIcon *)iconWithId:(NSString *)itemId {
    if (itemId.length == 0) {
        return nil;
    }
    for (MLTaskbarCornerIcon *icon in self.mutableIcons) {
        if ([icon.itemId isEqualToString:itemId]) {
            return [icon copy];
        }
    }
    return nil;
}

- (NSInteger)indexOfIconId:(NSString *)itemId {
    if (itemId.length == 0) {
        return NSNotFound;
    }
    for (NSUInteger i = 0; i < self.mutableIcons.count; i++) {
        if ([self.mutableIcons[i].itemId isEqualToString:itemId]) {
            return (NSInteger)i;
        }
    }
    return NSNotFound;
}

- (BOOL)addIcon:(MLTaskbarCornerIcon *)icon {
    if (![self iconIsValid:icon]) {
        return NO;
    }
    if (self.mutableIcons.count >= MLTaskbarCornerIconMaxCount) {
        return NO;
    }
    if ([self indexOfIconId:icon.itemId] != NSNotFound) {
        return NO;
    }
    MLTaskbarCornerIcon *copy = [icon copy];
    if (copy.itemId.length == 0) {
        copy.itemId = [[NSUUID UUID] UUIDString];
    }
    [self.mutableIcons addObject:copy];
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

- (BOOL)updateIcon:(MLTaskbarCornerIcon *)icon {
    if (![self iconIsValid:icon]) {
        return NO;
    }
    NSInteger idx = [self indexOfIconId:icon.itemId];
    if (idx == NSNotFound) {
        return NO;
    }
    self.mutableIcons[(NSUInteger)idx] = [icon copy];
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

- (BOOL)removeIconWithId:(NSString *)itemId {
    NSInteger idx = [self indexOfIconId:itemId];
    if (idx == NSNotFound) {
        return NO;
    }
    [self.mutableIcons removeObjectAtIndex:(NSUInteger)idx];
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

- (BOOL)setVisible:(BOOL)visible forIconId:(NSString *)itemId {
    NSInteger idx = [self indexOfIconId:itemId];
    if (idx == NSNotFound) {
        return NO;
    }
    MLTaskbarCornerIcon *icon = self.mutableIcons[(NSUInteger)idx];
    if (icon.visible == visible) {
        return NO;
    }
    icon.visible = visible;
    [self scheduleSave];
    [self notifyChanged];
    return YES;
}

@end
