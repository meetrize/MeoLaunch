#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const MLAccessibilityDidBecomeTrustedNotification;

/**
 * Shared Accessibility (AX) permission helpers:
 * check, system prompt, open Settings, and feature-triggered alerts.
 */
@interface MLAccessibilityPermission : NSObject

+ (BOOL)isTrusted;

/** When prompt=YES, may show the system AX trust sheet once. */
+ (BOOL)isTrustedPrompting:(BOOL)prompt;

/** Open System Settings → Privacy → Accessibility (Ventura+ URL with fallback). */
+ (void)openSystemSettings;

/**
 * If already trusted, returns YES.
 * Otherwise shows an alert (title a11y.title, body from `bodyKey`) with
 * 「打开系统设置」/「稍后」, opens Settings when confirmed, starts watching
 * for grant, and returns NO.
 */
+ (BOOL)ensureTrustedShowingAlertWithBodyKey:(NSString *)bodyKey;

/** Startup one-shot soft guide (respects UserDefaults "already prompted"). */
+ (void)showStartupGuideIfNeededWithBodyKey:(NSString *)bodyKey;

/** Reset the startup "already prompted" flag (e.g. Prefs retry). */
+ (void)resetStartupGuideFlag;

/** Observe app activation until AX is granted, then post DidBecomeTrusted. */
+ (void)beginWatchingForGrant;

@end

NS_ASSUME_NONNULL_END
