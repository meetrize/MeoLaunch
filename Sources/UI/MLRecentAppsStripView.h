#import <Cocoa/Cocoa.h>

#import "MLGridView.h" /* MLOverlayIconMenuAction / Flags */

@class MLIconCache;
@class MLRecentAppsStripView;

@protocol MLRecentAppsStripViewDelegate <NSObject>
- (void)recentAppsStrip:(MLRecentAppsStripView *)strip didActivatePath:(NSString *)path;
- (void)recentAppsStripDidClickBackground:(MLRecentAppsStripView *)strip;
- (void)recentAppsStrip:(MLRecentAppsStripView *)strip
         iconMenuFlags:(MLOverlayIconMenuFlags *)flags
               forPath:(NSString *)path;
- (void)recentAppsStrip:(MLRecentAppsStripView *)strip
 didSelectIconMenuAction:(MLOverlayIconMenuAction)action
                forPath:(NSString *)path
               folderId:(NSString *)folderId;
@end

/** Independent "recent apps" rail under the Overlay search field. */
@interface MLRecentAppsStripView : NSView

@property (nonatomic, weak) id<MLRecentAppsStripViewDelegate> delegate;
@property (nonatomic, strong) MLIconCache *iconCache;
/** Most-recent first; caller owns filtering/trim. */
@property (nonatomic, copy) NSArray<NSString *> *paths;

/** Preferred height when visible (icons + labels + padding). */
+ (CGFloat)preferredHeight;
/** How many icons fit in one row for the given strip width. */
+ (NSUInteger)maxCountForWidth:(CGFloat)width;

- (void)reloadData;
/** Icon frame in strip coordinates, or NSZeroRect. */
- (NSRect)iconRectAtIndex:(NSInteger)index;
- (NSImage *)iconImageAtIndex:(NSInteger)index;

@end
