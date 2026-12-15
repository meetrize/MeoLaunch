#import <Cocoa/Cocoa.h>

/** Prefs / menu: clear icon RAM+disk and reload from app bundles. */
FOUNDATION_EXPORT NSNotificationName const MLIconCacheRefreshRequestedNotification;

/**
 * Distributed notification posted by apps (e.g. scrcpy) when their runtime
 * Dock/taskbar icon and/or window title changes. userInfo:
 *   pid      — NSNumber (required)
 *   pngPath  — optional NSString path to a PNG file
 *   title    — optional NSString window title for the taskbar chip
 *   path     — optional app/executable path; resolved from pid when omitted
 *   windowID — optional NSNumber (CGWindowID) to scope title to one window
 */
FOUNDATION_EXPORT NSNotificationName const MLTaskbarRuntimeIconNotification;

@interface MLIconCache : NSObject

@property (nonatomic, assign) NSUInteger maxEntries; /* default 128 */
@property (nonatomic, assign) CGFloat iconPointSize; /* default 128 */

/**
 * When YES, successful loads also write slim PNG thumbnails under Caches
 * (single bitmap at display pixel size). RAM purge keeps disk; reopen reads
 * disk before iconForFile. Default NO (Taskbar); Overlay should enable.
 */
@property (nonatomic, assign) BOOL diskCacheEnabled;

/** Max on-disk thumbnails when diskCacheEnabled (default 256). */
@property (nonatomic, assign) NSUInteger diskCacheMaxEntries;

/// Returns cached image or nil if not yet loaded.
- (NSImage *)cachedIconForPath:(NSString *)path;

/**
 * Synchronously return a Slim icon (cache hit or rasterize once).
 * Prefer async loadIconForPath for grid fill; use this for rare UI paths
 * (e.g. launch animation) that must not hold a multi-rep Workspace image.
 */
- (NSImage *)slimIconForPath:(NSString *)path pointSize:(CGFloat)pointSize;

/// Load icon on a background queue; invokes onLoaded on the main queue when ready.
- (void)loadIconForPath:(NSString *)path onLoaded:(void (^)(NSString *path, NSImage *image))onLoaded;

/** Drop RAM entries only (disk thumbnails kept if enabled). */
- (void)purge;

/**
 * Drop RAM except paths that should stay warm (e.g. currently painted taskbar chips).
 * Avoids blank/placeholder flicker while reclaiming memory for idle icons.
 * Runtime overrides are always kept.
 */
- (void)purgeKeepingPaths:(NSSet<NSString *> *)keepPaths;

/**
 * Force re-read from app/Icon Services and replace the RAM entry when ready.
 * Old bitmap stays until the new slim icon is stored (no blank gap).
 */
- (void)reloadIconForPath:(NSString *)path
                 onLoaded:(void (^)(NSString *path, NSImage *image))onLoaded;

/** Remove on-disk thumbnails (no-op if diskCacheEnabled is NO). */
- (void)purgeDiskCache;

/**
 * Drop RAM and on-disk thumbnails so the next load re-reads app icons
 * (e.g. after an app replaced its icon).
 */
- (void)purgeAllCaches;

- (NSUInteger)cachedCount;

/**
 * Override the icon shown for an app path (taskbar chips). Survives RAM purge
 * until removeRuntimeIconForPath: or a new override. Image is slim-rasterized.
 */
- (void)setRuntimeIcon:(NSImage *)image forPath:(NSString *)path;

- (void)removeRuntimeIconForPath:(NSString *)path;

/** YES if a runtime override is installed for this path. */
- (BOOL)hasRuntimeIconForPath:(NSString *)path;

@end
