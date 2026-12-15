#import "MLKeyStrokeSimulator.h"

#import "MLAccessibilityPermission.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

typedef void (*MLCoreDockSendNotificationFn)(CFStringRef notification, void *arg);

@implementation MLKeyStrokeSimulator

+ (CGEventFlags)flagsForCommand:(BOOL)command
                         option:(BOOL)option
                        control:(BOOL)control
                          shift:(BOOL)shift {
    CGEventFlags flags = 0;
    if (command) {
        flags |= kCGEventFlagMaskCommand;
    }
    if (option) {
        flags |= kCGEventFlagMaskAlternate;
    }
    if (control) {
        flags |= kCGEventFlagMaskControl;
    }
    if (shift) {
        flags |= kCGEventFlagMaskShift;
    }
    return flags;
}

+ (void)postRawKey:(CGKeyCode)key
            keyDown:(BOOL)keyDown
              flags:(CGEventFlags)flags
             source:(CGEventSourceRef)source {
    CGEventRef ev = CGEventCreateKeyboardEvent(source, key, keyDown);
    if (!ev) {
        return;
    }
    CGEventSetFlags(ev, flags);
    CGEventPost(kCGHIDEventTap, ev);
    CGEventPost(kCGSessionEventTap, ev);
    CFRelease(ev);
}

+ (void)spinBriefly {
    usleep(12000);
}

/**
 * Mission Control / Exposé / Show Desktop ignore synthetic Ctrl+Arrow chords.
 * Invoke them the same way Dock does (private symbol via dlsym, with public fallbacks).
 */
+ (BOOL)sendDockNotification:(CFStringRef)name {
    if (!name) {
        return NO;
    }
    static MLCoreDockSendNotificationFn sSend;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *handle = dlopen("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", RTLD_LAZY);
        if (!handle) {
            handle = dlopen("/System/Library/PrivateFrameworks/Dock.framework/Dock", RTLD_LAZY);
        }
        if (handle) {
            sSend = (MLCoreDockSendNotificationFn)dlsym(handle, "CoreDockSendNotification");
        }
        if (!sSend) {
            /* Sometimes exported on the default image after Dock is loaded. */
            sSend = (MLCoreDockSendNotificationFn)dlsym(RTLD_DEFAULT, "CoreDockSendNotification");
        }
    });
    if (!sSend) {
        return NO;
    }
    sSend(name, NULL);
    return YES;
}

+ (BOOL)openMissionControlApp {
    NSArray<NSString *> *paths = @[
        @"/System/Applications/Mission Control.app",
        @"/System/Library/CoreServices/Mission Control.app",
        @"/Applications/Mission Control.app",
    ];
    for (NSString *path in paths) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            continue;
        }
        NSURL *url = [NSURL fileURLWithPath:path];
        if (@available(macOS 11.0, *)) {
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:url
                                                  configuration:[NSWorkspaceOpenConfiguration configuration]
                                              completionHandler:nil];
        } else {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
        return YES;
    }
    return NO;
}

/**
 * Handle chords that WindowServer swallows when synthesized.
 * Returns YES if the action was dispatched (caller should skip CGEvent).
 */
+ (BOOL)performSpecialSystemActionForKeyCode:(NSInteger)keyCode
                                     command:(BOOL)command
                                      option:(BOOL)option
                                     control:(BOOL)control
                                       shift:(BOOL)shift {
    /* Default Mission Control: ⌃↑ */
    if (control && !command && !option && !shift && keyCode == kVK_UpArrow) {
        if ([self sendDockNotification:CFSTR("com.apple.expose.awake")]) {
            NSLog(@"[MeoLaunch] Mission Control via CoreDock");
            return YES;
        }
        if ([self openMissionControlApp]) {
            NSLog(@"[MeoLaunch] Mission Control via app launch");
            return YES;
        }
        return NO;
    }
    /* Default Application Windows: ⌃↓ */
    if (control && !command && !option && !shift && keyCode == kVK_DownArrow) {
        if ([self sendDockNotification:CFSTR("com.apple.expose.front.awake")]) {
            NSLog(@"[MeoLaunch] App Exposé via CoreDock");
            return YES;
        }
        return NO;
    }
    /* Show Desktop (common): F11 without modifiers, or ⌃F11 varies — also ⌘F3 on some layouts.
     * Map plain F11 when no mods. */
    if (!control && !command && !option && !shift && keyCode == kVK_F11) {
        if ([self sendDockNotification:CFSTR("com.apple.showdesktop.awake")]) {
            NSLog(@"[MeoLaunch] Show Desktop via CoreDock");
            return YES;
        }
        return NO;
    }
    /* Mission Control key (F3) on Apple keyboards without mods */
    if (!control && !command && !option && !shift && keyCode == kVK_F3) {
        if ([self sendDockNotification:CFSTR("com.apple.expose.awake")]) {
            return YES;
        }
        return [self openMissionControlApp];
    }
    /* Launchpad (F4) */
    if (!control && !command && !option && !shift && keyCode == kVK_F4) {
        return [self sendDockNotification:CFSTR("com.apple.launchpad.toggle")];
    }
    return NO;
}

+ (void)postKeyCode:(NSInteger)keyCode
            command:(BOOL)command
             option:(BOOL)option
            control:(BOOL)control
              shift:(BOOL)shift {
    if (keyCode < 0 || keyCode > 0xFFFF) {
        return;
    }

    if ([self performSpecialSystemActionForKeyCode:keyCode
                                           command:command
                                            option:option
                                           control:control
                                             shift:shift]) {
        return;
    }

    if (![MLAccessibilityPermission isTrusted]) {
        NSLog(@"[MeoLaunch] key stroke skipped — Accessibility not trusted");
        return;
    }

    CGKeyCode code = (CGKeyCode)keyCode;
    CGEventFlags flags = [self flagsForCommand:command option:option control:control shift:shift];
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) {
        source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    }

    typedef struct {
        BOOL enabled;
        CGKeyCode key;
        CGEventFlags mask;
    } MLMod;
    MLMod mods[4] = {
        { control, kVK_Control, kCGEventFlagMaskControl },
        { option, kVK_Option, kCGEventFlagMaskAlternate },
        { shift, kVK_Shift, kCGEventFlagMaskShift },
        { command, kVK_Command, kCGEventFlagMaskCommand },
    };

    CGEventFlags accumulated = 0;
    for (int i = 0; i < 4; i++) {
        if (!mods[i].enabled) {
            continue;
        }
        accumulated |= mods[i].mask;
        [self postRawKey:mods[i].key keyDown:YES flags:accumulated source:source];
        [self spinBriefly];
    }

    [self postRawKey:code keyDown:YES flags:flags source:source];
    [self spinBriefly];
    [self postRawKey:code keyDown:NO flags:flags source:source];
    [self spinBriefly];

    for (int i = 3; i >= 0; i--) {
        if (!mods[i].enabled) {
            continue;
        }
        accumulated &= ~mods[i].mask;
        [self postRawKey:mods[i].key keyDown:NO flags:accumulated source:source];
        [self spinBriefly];
    }

    if (source) {
        CFRelease(source);
    }
}

@end
