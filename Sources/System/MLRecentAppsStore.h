#import <Cocoa/Cocoa.h>

FOUNDATION_EXPORT NSNotificationName const MLRecentAppsDidChangeNotification;

/**
 * Overlay-only "recently opened" app paths (LRU).
 * Written when the user launches an app from the Overlay (not system-wide).
 */
@interface MLRecentAppsStore : NSObject

/** Most-recent first. */
@property (nonatomic, copy, readonly) NSArray<NSString *> *paths;

+ (NSURL *)recentAppsFileURL;

- (instancetype)init;

- (BOOL)loadFromDisk;
- (BOOL)saveToDisk;
- (void)scheduleSave;

/**
 * Move path to front; trim to maxCount (clamped 1…20).
 * Returns YES if the list changed.
 */
- (BOOL)recordPath:(NSString *)path maxCount:(NSUInteger)maxCount;

/** Drop missing/invalid bundles; returns YES if anything removed. */
- (BOOL)pruneMissingApps;

- (BOOL)removePath:(NSString *)path;
/** Drop oldest entries until count ≤ maxCount. */
- (BOOL)trimToMaxCount:(NSUInteger)maxCount;
- (void)clearAll;

@end
