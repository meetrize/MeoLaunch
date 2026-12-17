#import "MLSystemDockHider.h"

#import <AppKit/AppKit.h>

static NSString *const MLDockDomain = @"com.apple.dock";
static NSString *const MLDockKeyAutohide = @"autohide";
static NSString *const MLDockKeyDelay = @"autohide-delay";
static NSString *const MLDockKeyNoBounce = @"no-bouncing";
/** Long enough that edge hover never reveals the Dock in normal use. */
static const double MLDockHideDelaySeconds = 1000.0;

@implementation MLSystemDockHider

+ (NSURL *)backupURL {
    NSArray<NSURL *> *urls =
        [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                               inDomains:NSUserDomainMask];
    NSURL *dir = [urls.firstObject URLByAppendingPathComponent:@"meoLaunch" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:NULL];
    return [dir URLByAppendingPathComponent:@"dock-hide-backup.plist"];
}

+ (BOOL)isApplied {
    NSDictionary *bak = [NSDictionary dictionaryWithContentsOfURL:[self backupURL]];
    return [bak[@"applied"] boolValue];
}

+ (id)dockPrefObjectForKey:(NSString *)key {
    CFPropertyListRef raw =
        CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)MLDockDomain);
    if (!raw) {
        return nil;
    }
    id obj = CFBridgingRelease(raw);
    return obj;
}

+ (void)setDockPrefObject:(nullable id)obj forKey:(NSString *)key {
    if (obj) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)obj,
                                 (__bridge CFStringRef)MLDockDomain);
    } else {
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 NULL,
                                 (__bridge CFStringRef)MLDockDomain);
    }
}

+ (void)synchronizeDockPrefs {
    CFPreferencesAppSynchronize((__bridge CFStringRef)MLDockDomain);
}

+ (void)restartDock {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/killall"];
    task.arguments = @[ @"Dock" ];
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        NSLog(@"[MeoLaunch] killall Dock failed: %@", err.localizedDescription);
    }
}

+ (NSDictionary *)captureBackup {
    id autohide = [self dockPrefObjectForKey:MLDockKeyAutohide];
    id delay = [self dockPrefObjectForKey:MLDockKeyDelay];
    id bounce = [self dockPrefObjectForKey:MLDockKeyNoBounce];
    NSMutableDictionary *bak = [NSMutableDictionary dictionary];
    bak[@"applied"] = @YES;
    bak[@"capturedAt"] = @([[NSDate date] timeIntervalSince1970]);
    if (autohide) {
        bak[@"hadAutohide"] = @YES;
        bak[@"autohide"] = autohide;
    } else {
        bak[@"hadAutohide"] = @NO;
    }
    if (delay) {
        bak[@"hadDelay"] = @YES;
        bak[@"delay"] = delay;
    } else {
        bak[@"hadDelay"] = @NO;
    }
    if (bounce) {
        bak[@"hadNoBounce"] = @YES;
        bak[@"noBounce"] = bounce;
    } else {
        bak[@"hadNoBounce"] = @NO;
    }
    return bak;
}

+ (void)writeBackup:(NSDictionary *)bak {
    [bak writeToURL:[self backupURL] atomically:YES];
}

+ (void)clearBackupFile {
    [[NSFileManager defaultManager] removeItemAtURL:[self backupURL] error:NULL];
}

+ (void)applyHideDefaults {
    [self setDockPrefObject:@YES forKey:MLDockKeyAutohide];
    [self setDockPrefObject:@(MLDockHideDelaySeconds) forKey:MLDockKeyDelay];
    [self setDockPrefObject:@YES forKey:MLDockKeyNoBounce];
    [self synchronizeDockPrefs];
    [self restartDock];
}

+ (void)restoreFromBackup:(NSDictionary *)bak {
    if ([bak[@"hadAutohide"] boolValue]) {
        [self setDockPrefObject:bak[@"autohide"] forKey:MLDockKeyAutohide];
    } else {
        [self setDockPrefObject:nil forKey:MLDockKeyAutohide];
    }
    if ([bak[@"hadDelay"] boolValue]) {
        [self setDockPrefObject:bak[@"delay"] forKey:MLDockKeyDelay];
    } else {
        [self setDockPrefObject:nil forKey:MLDockKeyDelay];
    }
    if ([bak[@"hadNoBounce"] boolValue]) {
        [self setDockPrefObject:bak[@"noBounce"] forKey:MLDockKeyNoBounce];
    } else {
        [self setDockPrefObject:nil forKey:MLDockKeyNoBounce];
    }
    [self synchronizeDockPrefs];
    [self restartDock];
}

+ (void)setSystemDockHidden:(BOOL)hidden {
    NSURL *url = [self backupURL];
    NSDictionary *existing = [NSDictionary dictionaryWithContentsOfURL:url];
    BOOL applied = [existing[@"applied"] boolValue];

    if (hidden) {
        if (!applied) {
            NSDictionary *bak = [self captureBackup];
            [self writeBackup:bak];
        }
        [self applyHideDefaults];
        NSLog(@"[MeoLaunch] system Dock edge-reveal suppressed (autohide-delay=%.0f)",
              MLDockHideDelaySeconds);
        return;
    }

    if (applied && existing) {
        [self restoreFromBackup:existing];
        [self clearBackupFile];
        NSLog(@"[MeoLaunch] system Dock prefs restored");
        return;
    }

    /* Preference off and we never applied — leave Dock alone. */
}

@end
