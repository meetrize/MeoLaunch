#import "MLAccessibilityPermission.h"

#import "MLStrings.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

NSNotificationName const MLAccessibilityDidBecomeTrustedNotification =
    @"MLAccessibilityDidBecomeTrustedNotification";

static NSString *const kMLDidPromptAccessibilityKey = @"MLDidPromptAccessibilityGuide";
static BOOL sWatchingGrant = NO;
static id sBecomeActiveObserver = nil;
static NSTimer *sPollTimer = nil;

@implementation MLAccessibilityPermission

+ (BOOL)isTrusted {
    return AXIsProcessTrusted() ? YES : NO;
}

+ (BOOL)isTrustedPrompting:(BOOL)prompt {
    NSDictionary *opts = @{
        (__bridge NSString *)kAXTrustedCheckOptionPrompt : @(prompt)
    };
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts) ? YES : NO;
}

+ (void)openSystemSettings {
    NSURL *legacy =
        [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
    if (@available(macOS 13.0, *)) {
        NSURL *ventura = [NSURL
            URLWithString:
                @"x-apple.systempreferences:com.apple.Settings.PrivacySecurity.extension?Privacy_Accessibility"];
        if ([[NSWorkspace sharedWorkspace] openURL:ventura]) {
            [self beginWatchingForGrant];
            return;
        }
    }
    [[NSWorkspace sharedWorkspace] openURL:legacy];
    [self beginWatchingForGrant];
}

+ (void)stopWatchingForGrant {
    sWatchingGrant = NO;
    if (sBecomeActiveObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:sBecomeActiveObserver];
        sBecomeActiveObserver = nil;
    }
    [sPollTimer invalidate];
    sPollTimer = nil;
}

+ (void)notifyIfTrusted {
    if (![self isTrusted]) {
        return;
    }
    [self stopWatchingForGrant];
    [[NSNotificationCenter defaultCenter] postNotificationName:MLAccessibilityDidBecomeTrustedNotification
                                                        object:nil];
    NSLog(@"[MeoLaunch] Accessibility permission granted");
}

+ (void)beginWatchingForGrant {
    if ([self isTrusted]) {
        [self notifyIfTrusted];
        return;
    }
    if (sWatchingGrant) {
        return;
    }
    sWatchingGrant = YES;

    sBecomeActiveObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:NSApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(__unused NSNotification *note) {
                    [MLAccessibilityPermission notifyIfTrusted];
                }];

    sPollTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                 repeats:YES
                                                   block:^(__unused NSTimer *timer) {
                                                       [MLAccessibilityPermission notifyIfTrusted];
                                                   }];
    /* Stop polling after a few minutes to avoid forever wakeups. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(180 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   ^{
                       if (sWatchingGrant && ![MLAccessibilityPermission isTrusted]) {
                           [MLAccessibilityPermission stopWatchingForGrant];
                       }
                   });
}

+ (BOOL)runAlertWithBodyKey:(NSString *)bodyKey {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [MLStrings t:@"a11y.title"];
    alert.informativeText = [MLStrings t:(bodyKey.length > 0 ? bodyKey : @"a11y.body")];
    [alert addButtonWithTitle:[MLStrings t:@"a11y.open_settings"]];
    [alert addButtonWithTitle:[MLStrings t:@"a11y.later"]];
    NSModalResponse resp = [alert runModal];
    if (resp == NSAlertFirstButtonReturn) {
        /* Also nudge the system trust prompt when possible. */
        (void)[self isTrustedPrompting:YES];
        [self openSystemSettings];
        return YES;
    }
    return NO;
}

+ (BOOL)ensureTrustedShowingAlertWithBodyKey:(NSString *)bodyKey {
    if ([self isTrusted]) {
        return YES;
    }
    /* Nudge system sheet first (no-op if already decided). */
    if ([self isTrustedPrompting:YES]) {
        return YES;
    }
    [self runAlertWithBodyKey:bodyKey];
    return [self isTrusted];
}

+ (void)showStartupGuideIfNeededWithBodyKey:(NSString *)bodyKey {
    if ([self isTrusted]) {
        return;
    }
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud boolForKey:kMLDidPromptAccessibilityKey]) {
        return;
    }
    [ud setBool:YES forKey:kMLDidPromptAccessibilityKey];
    [self runAlertWithBodyKey:bodyKey];
}

+ (void)resetStartupGuideFlag {
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kMLDidPromptAccessibilityKey];
}

@end
