#import <Cocoa/Cocoa.h>

@class MLChipLocatorPanel;
@class MLIconCache;

NS_ASSUME_NONNULL_BEGIN

@protocol MLChipLocatorPanelDelegate <NSObject>
- (void)chipLocatorPanelQueryDidChange:(MLChipLocatorPanel *)panel;
- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didMoveHighlightBy:(NSInteger)delta;
- (void)chipLocatorPanelDidConfirm:(MLChipLocatorPanel *)panel;
- (void)chipLocatorPanelDidCancel:(MLChipLocatorPanel *)panel;
- (void)chipLocatorPanelDidClickShowAll:(MLChipLocatorPanel *)panel;
- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didClickRow:(NSInteger)row;
/** Close window / quit process for a candidate (row ✕ button). */
- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didClickCloseCandidateIndex:(NSInteger)index;
/** Mouse hover over a candidate row (or keyboard highlight). */
- (void)chipLocatorPanel:(MLChipLocatorPanel *)panel didHoverCandidateIndex:(NSInteger)index;
@end

/** One list row: section header, candidate, empty placeholder, or show-all footer. */
@interface MLChipLocatorRow : NSObject
@property (nonatomic, assign) BOOL isSectionHeader;
@property (nonatomic, assign) BOOL isShowAllFooter;
@property (nonatomic, assign) BOOL isEmptyPlaceholder;
@property (nonatomic, copy, nullable) NSString *headerTitle;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@property (nonatomic, copy, nullable) NSString *iconPath;
@property (nonatomic, assign) BOOL busy; /* Cursor/Zed AI turn in progress */
@property (nonatomic, assign) BOOL canClose; /* show ✕ — window close or quit process */
@property (nonatomic, copy, nullable) NSString *closeToolTip;
@property (nonatomic, assign) NSInteger candidateIndex; /* index into filtered candidates; -1 if n/a */
@property (nonatomic, assign) NSUInteger remainingHiddenCount; /* for show-all footer */
@end

@interface MLChipLocatorPanel : NSPanel <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>

@property (nonatomic, weak) id<MLChipLocatorPanelDelegate> locatorDelegate;
@property (nonatomic, weak) MLIconCache *iconCache;
@property (nonatomic, copy) NSArray<MLChipLocatorRow *> *rows;
@property (nonatomic, assign) NSInteger highlightedCandidateIndex; /* among candidates, not table rows */
@property (nonatomic, copy) NSString *query;
@property (nonatomic, assign, readonly) BOOL showingAll;

- (instancetype)initPanel;
- (void)reloadListKeepingHighlight:(BOOL)keep;
- (void)focusSearchField;
- (void)setShowingAll:(BOOL)showingAll;
- (void)updateEmptyMessage:(nullable NSString *)message;
/**
 * Place the panel on `screen`. Uses the last dragged origin when still on-screen;
 * otherwise horizontally + vertically centered in the visible frame.
 */
- (void)layoutForScreen:(NSScreen *)screen;
/** Persist current origin (call on hide / after user drag). */
- (void)persistFrameOrigin;
/** Advance busy spinner phase and repaint busy rows (call from a timer). */
- (void)tickBusyAnimation;

@end

NS_ASSUME_NONNULL_END
