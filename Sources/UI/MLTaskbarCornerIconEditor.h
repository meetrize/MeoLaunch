#import <Cocoa/Cocoa.h>

@class MLTaskbarCornerIconStore;

NS_ASSUME_NONNULL_BEGIN

/** Lightweight panel to add a trailing corner icon (app + shortcut + click mode). */
@interface MLTaskbarCornerIconEditor : NSObject

- (instancetype)initWithStore:(MLTaskbarCornerIconStore *)store;

- (void)showAddPanel;

@end

NS_ASSUME_NONNULL_END
