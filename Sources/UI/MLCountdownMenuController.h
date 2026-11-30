#import <Cocoa/Cocoa.h>

@class MLCountdownStore;
@class MLCountdownEditorWindow;

NS_ASSUME_NONNULL_BEGIN

/** Rebuilds the countdown section inside the status-item NSMenu (doc/25 §2.1). */
@interface MLCountdownMenuController : NSObject

@property (nonatomic, weak) MLCountdownStore *store;
@property (nonatomic, weak) MLCountdownEditorWindow *editor;

/** Menu items used as anchors (must already be in `menu`). */
@property (nonatomic, weak) NSMenuItem *addCountdownItem;
@property (nonatomic, weak) NSMenuItem *quitItem;

- (instancetype)initWithStore:(MLCountdownStore *)store
                       editor:(MLCountdownEditorWindow *)editor;

/** Remove old countdown rows and insert sorted pill rows above Add. */
- (void)rebuildSectionInMenu:(NSMenu *)menu;

@end

NS_ASSUME_NONNULL_END
