#import <Cocoa/Cocoa.h>

@class MLCountdownStore;

NS_ASSUME_NONNULL_BEGIN

/** Merged menu-bar countdown text (doc/25 §2.2). One variable StatusItem. */
@interface MLCountdownStatusController : NSObject

@property (nonatomic, assign, readonly, getter=isRunning) BOOL running;
@property (nonatomic, weak, nullable) NSMenu *sharedMenu;

- (instancetype)initWithStore:(MLCountdownStore *)store;

- (void)start;
- (void)stop;
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
