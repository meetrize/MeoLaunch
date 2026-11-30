#import <Cocoa/Cocoa.h>

@class MLCountdownStore;
@class MLCountdownItem;

NS_ASSUME_NONNULL_BEGIN

@interface MLCountdownEditorWindow : NSObject

- (instancetype)initWithStore:(MLCountdownStore *)store;

/** Present empty form for a new countdown. */
- (void)showNew;

/** Present form editing an existing item (by id snapshot). */
- (void)showEditItem:(MLCountdownItem *)item;

@end

NS_ASSUME_NONNULL_END
