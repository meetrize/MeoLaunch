#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Fire a key chord. Known system chords (⌃↑ Mission Control, ⌃↓ App Exposé, F3/F4/F11)
 * use Dock notifications / app launch — synthetic CGEvents are ignored by WindowServer.
 * Other chords are posted via CGEvent (needs Accessibility).
 */
@interface MLKeyStrokeSimulator : NSObject

+ (void)postKeyCode:(NSInteger)keyCode
            command:(BOOL)command
             option:(BOOL)option
            control:(BOOL)control
              shift:(BOOL)shift;

@end

NS_ASSUME_NONNULL_END
