#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/** Custom menu row: pill title + remaining; click → edit; gear → actions menu. */
@interface MLCountdownMenuRowView : NSView

@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, weak, nullable) id target;
@property (nonatomic, assign, nullable) SEL action;          /* edit */
@property (nonatomic, assign, nullable) SEL moreAction;      /* show actions menu */
@property (nonatomic, assign) BOOL expired;

- (void)setPillTitle:(NSString *)title remaining:(NSString *)remaining;

@end

NS_ASSUME_NONNULL_END
