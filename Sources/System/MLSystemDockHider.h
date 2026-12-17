#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Hides the macOS Dock so the bottom (or side) edge no longer reveals it.
 *
 * Mechanism: enable Dock autohide and set `autohide-delay` to a very large
 * value (standard approach used by Dock-replacement apps). ⌥⌘D still toggles
 * the Dock explicitly.
 *
 * When enabling, previous Dock prefs are backed up under Application Support
 * and restored when hiding is turned off.
 */
@interface MLSystemDockHider : NSObject

/** Apply or restore based on the MeoLaunch preference. Safe to call repeatedly. */
+ (void)setSystemDockHidden:(BOOL)hidden;

/** YES if MeoLaunch currently holds an active Dock-hide backup (prefs applied). */
+ (BOOL)isApplied;

@end

NS_ASSUME_NONNULL_END
