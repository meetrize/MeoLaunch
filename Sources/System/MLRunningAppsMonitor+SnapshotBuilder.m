#import "MLRunningAppsMonitor+Private.h"

#import "MLAXWindowHelper.h"
#import "MLScreenGeometry.h"

#import <ApplicationServices/ApplicationServices.h>
#include <sys/stat.h>

@implementation MLRunningAppsMonitor (SnapshotBuilder)

- (BOOL)isIgnoredOwnerName:(NSString *)owner {
    if (owner.length == 0) {
        return NO;
    }
    static NSSet<NSString *> *ignored;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ignored = [NSSet setWithArray:@[
            @"Window Server",
            @"Dock",
            @"SystemUIServer",
            @"Control Center",
            @"Notification Center",
            @"Spotlight",
            @"loginwindow",
        ]];
    });
    return [ignored containsObject:owner];
}
- (MLTaskbarWindowInfo *)windowInfoFromCGDict:(CFDictionaryRef)info {
    if (!info) {
        return nil;
    }

    CFNumberRef layerRef = CFDictionaryGetValue(info, kCGWindowLayer);
    int layer = 0;
    if (layerRef) {
        CFNumberGetValue(layerRef, kCFNumberIntType, &layer);
    }
    if (layer != 0) {
        return nil;
    }

    CGRect bounds = CGRectZero;
    CFDictionaryRef boundsDict = CFDictionaryGetValue(info, kCGWindowBounds);
    if (!boundsDict || !CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds)) {
        return nil;
    }
    /* Drop tiny chrome / status scraps — not real taskbar windows */
    if (bounds.size.width < 100.0 || bounds.size.height < 80.0) {
        return nil;
    }

    CFNumberRef alphaRef = CFDictionaryGetValue(info, kCGWindowAlpha);
    if (alphaRef) {
        double alpha = 1.0;
        CFNumberGetValue(alphaRef, kCFNumberDoubleType, &alpha);
        if (alpha < 0.1) {
            return nil;
        }
    }

    CFStringRef ownerNameRef = CFDictionaryGetValue(info, kCGWindowOwnerName);
    if (ownerNameRef) {
        NSString *ownerName = (__bridge NSString *)ownerNameRef;
        if ([self isIgnoredOwnerName:ownerName]) {
            return nil;
        }
    }

    CFNumberRef pidRef = CFDictionaryGetValue(info, kCGWindowOwnerPID);
    pid_t pid = 0;
    if (pidRef) {
        CFNumberGetValue(pidRef, kCFNumberIntType, &pid);
    }
    if (pid <= 0) {
        return nil;
    }

    NSString *path = self.pidPathMap[@(pid)];
    if (path.length == 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (![self shouldTrackApplication:app]) {
            return nil;
        }
        path = app.bundleURL.path;
        if (path.length > 0) {
            self.pidPathMap[@(pid)] = path;
        }
    }
    if (path.length == 0) {
        return nil;
    }

    /* Finder desktop wallpaper is near-full-screen layer 0 — not a folder window chip. */
    NSString *bid = nil;
    NSRunningApplication *ownerApp =
        [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (ownerApp) {
        bid = ownerApp.bundleIdentifier;
    }
    if (bid.length == 0) {
        bid = [[NSBundle bundleWithPath:path] bundleIdentifier];
    }
    BOOL isFinder = [bid isEqualToString:@"com.apple.finder"];
    if (!isFinder) {
        NSString *std = path.stringByStandardizingPath.lowercaseString;
        isFinder = [std hasSuffix:@"/finder.app"] ||
                   [std isEqualToString:@"/system/library/coreServices/finder.app"];
    }
    if (isFinder && [MLScreenGeometry quartzBoundsLooksLikeDesktopWallpaper:bounds]) {
        return nil;
    }

    CFNumberRef winRef = CFDictionaryGetValue(info, kCGWindowNumber);
    CGWindowID wid = 0;
    if (winRef) {
        CFNumberGetValue(winRef, kCFNumberIntType, &wid);
    }

    NSString *title = @"";
    CFStringRef nameRef = CFDictionaryGetValue(info, kCGWindowName);
    if (nameRef) {
        title = [self truncateTitle:(__bridge NSString *)nameRef];
    }
    /* Nameless small-ish panels are rarely useful; large nameless windows still count
       (titles often empty without Screen Recording). */
    if (title.length == 0 && (bounds.size.width < 200.0 || bounds.size.height < 150.0)) {
        return nil;
    }

    MLTaskbarWindowInfo *w = [[MLTaskbarWindowInfo alloc] init];
    w.path = path;
    w.pid = pid;
    w.windowID = wid;
    w.title = title;
    w.bundleID = nil;
    w.bounds = bounds;
    w.minimized = NO;
    return w;
}
- (void)appendOnScreenWindowsFromList:(CFArrayRef)list
                                 into:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                        seenWindowIDs:(NSMutableSet<NSNumber *> *)seen
                          withWindows:(NSMutableSet<NSString *> *)withWindows
                                  cap:(NSUInteger)cap {
    if (!list) {
        return;
    }
    CFIndex count = CFArrayGetCount(list);
    for (CFIndex i = 0; i < count && windows.count < cap; i++) {
        CFDictionaryRef info = (CFDictionaryRef)CFArrayGetValueAtIndex(list, i);
        MLTaskbarWindowInfo *w = [self windowInfoFromCGDict:info];
        if (!w) {
            continue;
        }
        if (w.windowID != 0 && [seen containsObject:@(w.windowID)]) {
            continue;
        }
        if (w.windowID != 0) {
            [seen addObject:@(w.windowID)];
            MLTaskbarWindowInfo *prev = self.lastSeenWindows[@(w.windowID)];
            if (prev && prev.seenOrder > 0) {
                w.seenOrder = prev.seenOrder;
            }
            if (w.title.length == 0 && prev.title.length > 0) {
                w.title = prev.title;
            }
        }
        [windows addObject:w];
        if (w.path.length > 0) {
            [withWindows addObject:w.path];
        }
    }
}
- (MLTaskbarWindowInfo *)copyWindowInfo:(MLTaskbarWindowInfo *)src minimized:(BOOL)minimized {
    MLTaskbarWindowInfo *w = [[MLTaskbarWindowInfo alloc] init];
    w.path = src.path;
    w.bundleID = src.bundleID;
    w.pid = src.pid;
    w.windowID = src.windowID;
    w.title = src.title;
    w.bounds = src.bounds;
    w.minimized = minimized;
    w.seenOrder = src.seenOrder;
    return w;
}
- (NSString *)appDisplayNameForPid:(pid_t)pid path:(NSString *)path {
    if (pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (app.localizedName.length > 0) {
            return app.localizedName;
        }
    }
    if (path.length > 0) {
        return path.lastPathComponent.stringByDeletingPathExtension;
    }
    return @"";
}
- (BOOL)title:(NSString *)title isGenericForAppName:(NSString *)appName {
    if (title.length == 0) {
        return YES;
    }
    if (appName.length == 0) {
        return NO;
    }
    if ([title caseInsensitiveCompare:appName] == NSOrderedSame) {
        return YES;
    }
    /* "Google Chrome", "Cursor", "Code" etc. as sole title */
    return NO;
}
- (NSString *)preferredTaskTitleFromWindowTitle:(NSString *)title appName:(NSString *)appName {
    if (title.length == 0) {
        return @"";
    }
    NSString *t = title;
    if (appName.length > 0) {
        for (NSString *sep in @[ @" — ", @" – ", @" - " ]) {
            NSString *suffix = [sep stringByAppendingString:appName];
            if ([t hasSuffix:suffix] && t.length > suffix.length) {
                t = [t substringToIndex:t.length - suffix.length];
                break;
            }
        }
    }
    return t;
}

#pragma mark - Cursor composite titles (workspace + tab)

- (BOOL)isCursorAppPath:(NSString *)path bundleID:(NSString *)bundleID {
    if ([bundleID isEqualToString:@"com.todesktop.230313mzl4w4u92"]) {
        return YES;
    }
    if (path.length == 0) {
        return NO;
    }
    if ([[path lastPathComponent] isEqualToString:@"Cursor.app"]) {
        return YES;
    }
    return [[[NSBundle bundleWithPath:path] bundleIdentifier]
        isEqualToString:@"com.todesktop.230313mzl4w4u92"];
}

- (NSString *)cursorStorageJSONPath {
    const char *override = getenv("ML_CURSOR_STORAGE_JSON");
    if (override && override[0] != '\0') {
        return @(override);
    }
    return [NSHomeDirectory() stringByAppendingPathComponent:
        @"Library/Application Support/Cursor/User/globalStorage/storage.json"];
}

- (NSString *)cursorWorkspaceStorageRoot {
    const char *override = getenv("ML_CURSOR_WORKSPACE_STORAGE");
    if (override && override[0] != '\0') {
        return @(override);
    }
    return [NSHomeDirectory() stringByAppendingPathComponent:
        @"Library/Application Support/Cursor/User/workspaceStorage"];
}

- (NSString *)cursorWorkspaceDisplayNameFromFolderURI:(NSString *)folder {
    if (folder.length == 0) {
        return nil;
    }
    NSString *path = folder;
    if ([path hasPrefix:@"file://"]) {
        NSURL *url = [NSURL URLWithString:path];
        path = url.path.length > 0 ? url.path : [path substringFromIndex:@"file://".length];
    } else if ([path hasPrefix:@"vscode-remote://"] || [path containsString:@"://"]) {
        /* remote URI — last path segment after decoding */
        NSString *decoded =
            [path stringByRemovingPercentEncoding] ?: path;
        path = decoded;
    }
    path = [path stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"/"]];
    NSString *last = path.lastPathComponent;
    return last.length > 0 ? last : nil;
}

/**
 * Cached storage.json root object. Cursor 3.30 often leaves openedWindows empty
 * and only fills lastActiveWindow — chip titles must also read backupWorkspaces
 * + workspaceStorage for known folder names.
 */
- (NSDictionary *)cursorStorageJSONObject {
    static NSDictionary *cached = nil;
    static time_t cachedMtime = 0;
    static NSTimeInterval cachedAt = 0;
    NSString *path = [self cursorStorageJSONPath];
    struct stat st = {0};
    BOOL hasFile = (stat(path.fileSystemRepresentation, &st) == 0);
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (cached && hasFile && st.st_mtime == cachedMtime && (now - cachedAt) < 2.0) {
        return cached;
    }
    if (cached && !hasFile && (now - cachedAt) < 2.0) {
        return cached;
    }
    cachedAt = now;
    cachedMtime = hasFile ? st.st_mtime : 0;
    if (!hasFile) {
        cached = @{};
        return cached;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) {
        cached = @{};
        return cached;
    }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    cached = [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : @{};
    return cached;
}

/**
 * windowsState folder entries: { name, rect, lastActive }. Cached a few seconds /
 * until storage.json mtime changes. Cursor 3.30 often leaves CG/AX title as the
 * tab only — chip text needs the workspace folder name prepended.
 */
- (NSArray<NSDictionary *> *)cursorWindowsStateFolderEntries {
    static NSArray<NSDictionary *> *cached = nil;
    static time_t cachedMtime = 0;
    static NSTimeInterval cachedAt = 0;
    NSString *path = [self cursorStorageJSONPath];
    struct stat st = {0};
    BOOL hasFile = (stat(path.fileSystemRepresentation, &st) == 0);
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (cached && hasFile && st.st_mtime == cachedMtime && (now - cachedAt) < 2.0) {
        return cached;
    }
    if (cached && !hasFile && (now - cachedAt) < 2.0) {
        return cached;
    }
    cachedAt = now;
    cachedMtime = hasFile ? st.st_mtime : 0;
    NSDictionary *root = [self cursorStorageJSONObject];
    NSDictionary *windowsState = root[@"windowsState"];
    if (![windowsState isKindOfClass:[NSDictionary class]]) {
        cached = @[];
        return cached;
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    void (^appendEntry)(NSDictionary *, BOOL) = ^(NSDictionary *win, BOOL lastActive) {
        if (![win isKindOfClass:[NSDictionary class]]) {
            return;
        }
        NSString *folder = win[@"folder"];
        NSString *name = [self cursorWorkspaceDisplayNameFromFolderURI:folder];
        NSDictionary *ui = win[@"uiState"];
        if (name.length == 0 || ![ui isKindOfClass:[NSDictionary class]]) {
            return;
        }
        id xObj = ui[@"x"];
        id yObj = ui[@"y"];
        id wObj = ui[@"width"];
        id hObj = ui[@"height"];
        if (![xObj respondsToSelector:@selector(doubleValue)] ||
            ![yObj respondsToSelector:@selector(doubleValue)] ||
            ![wObj respondsToSelector:@selector(doubleValue)] ||
            ![hObj respondsToSelector:@selector(doubleValue)]) {
            return;
        }
        CGFloat w = [wObj doubleValue];
        CGFloat h = [hObj doubleValue];
        if (w < 200.0 || h < 150.0) {
            return;
        }
        CGRect rect = CGRectMake([xObj doubleValue], [yObj doubleValue], w, h);
        [out addObject:@{
            @"name" : name,
            @"rect" : [NSValue valueWithRect:NSRectFromCGRect(rect)],
            @"lastActive" : @(lastActive),
        }];
    };
    id opened = windowsState[@"openedWindows"];
    if ([opened isKindOfClass:[NSArray class]]) {
        for (id win in (NSArray *)opened) {
            appendEntry(win, NO);
        }
    }
    id last = windowsState[@"lastActiveWindow"];
    if ([last isKindOfClass:[NSDictionary class]]) {
        appendEntry((NSDictionary *)last, YES);
    }
    cached = [out copy];
    return cached;
}

/** Folder display names from storage.json backupWorkspaces (open/recent roots). */
- (NSArray<NSString *> *)cursorBackupWorkspaceNames {
    NSDictionary *root = [self cursorStorageJSONObject];
    NSDictionary *backup = root[@"backupWorkspaces"];
    if (![backup isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    void (^addURI)(id) = ^(id uri) {
        if (![uri isKindOfClass:[NSString class]] || [(NSString *)uri length] == 0) {
            return;
        }
        NSString *name = [self cursorWorkspaceDisplayNameFromFolderURI:(NSString *)uri];
        if (name.length > 0 && ![names containsObject:name]) {
            [names addObject:name];
        }
    };
    id folders = backup[@"folders"];
    if ([folders isKindOfClass:[NSArray class]]) {
        for (id entry in (NSArray *)folders) {
            if ([entry isKindOfClass:[NSDictionary class]]) {
                addURI([(NSDictionary *)entry objectForKey:@"folderUri"]);
            } else {
                addURI(entry);
            }
        }
    }
    id workspaces = backup[@"workspaces"];
    if ([workspaces isKindOfClass:[NSArray class]]) {
        for (id entry in (NSArray *)workspaces) {
            if (![entry isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            addURI([(NSDictionary *)entry objectForKey:@"configURI"]
                       ?: [(NSDictionary *)entry objectForKey:@"configUri"]
                       ?: [(NSDictionary *)entry objectForKey:@"folderUri"]);
        }
    }
    return names;
}

/**
 * All workspaceStorage/<id>/workspace.json folder names. Cursor often leaves
 * windowsState.openedWindows empty; without this, bare titles like
 * "macquickfinder" never parse and sticky wrongly keeps the previous project.
 */
- (NSArray<NSString *> *)cursorWorkspaceStorageNames {
    static NSArray<NSString *> *cached = nil;
    static NSTimeInterval cachedAt = 0;
    static NSUInteger cachedCount = 0;
    NSString *root = [self cursorWorkspaceStorageRoot];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSArray *dirs =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:NULL] ?: @[];
    if (cached && dirs.count == cachedCount && (now - cachedAt) < 8.0) {
        return cached;
    }
    cachedAt = now;
    cachedCount = dirs.count;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *dir in dirs) {
        if ([dir hasPrefix:@"."]) {
            continue;
        }
        NSString *jsonPath =
            [[root stringByAppendingPathComponent:dir] stringByAppendingPathComponent:@"workspace.json"];
        NSData *data = [NSData dataWithContentsOfFile:jsonPath];
        if (data.length == 0) {
            continue;
        }
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![obj isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *dict = (NSDictionary *)obj;
        NSString *folder = nil;
        id folderValue = dict[@"folder"];
        if ([folderValue isKindOfClass:[NSString class]]) {
            folder = folderValue;
        } else {
            id ws = dict[@"workspace"];
            if ([ws isKindOfClass:[NSString class]]) {
                folder = ws;
            }
        }
        NSString *name = [self cursorWorkspaceDisplayNameFromFolderURI:folder];
        if (name.length > 0 && ![names containsObject:name]) {
            [names addObject:name];
        }
    }
    cached = [names copy];
    return cached;
}

- (NSArray<NSString *> *)cursorKnownWorkspaceNames {
    static NSArray<NSString *> *cached = nil;
    static NSTimeInterval cachedAt = 0;
    static time_t storageMtime = 0;
    static NSUInteger storageDirCount = 0;
    NSString *storagePath = [self cursorStorageJSONPath];
    struct stat st = {0};
    BOOL hasFile = (stat(storagePath.fileSystemRepresentation, &st) == 0);
    NSString *wsRoot = [self cursorWorkspaceStorageRoot];
    NSArray *dirs =
        [[NSFileManager defaultManager] contentsOfDirectoryAtPath:wsRoot error:NULL] ?: @[];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (cached && (now - cachedAt) < 2.0 &&
        ((hasFile && st.st_mtime == storageMtime) || (!hasFile && storageMtime == 0)) &&
        dirs.count == storageDirCount) {
        return cached;
    }
    cachedAt = now;
    storageMtime = hasFile ? st.st_mtime : 0;
    storageDirCount = dirs.count;

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    void (^addName)(NSString *) = ^(NSString *name) {
        if (name.length == 0) {
            return;
        }
        for (NSString *existing in names) {
            if ([existing caseInsensitiveCompare:name] == NSOrderedSame) {
                return;
            }
        }
        [names addObject:name];
    };
    for (NSDictionary *entry in [self cursorWindowsStateFolderEntries]) {
        addName(entry[@"name"]);
    }
    for (NSString *name in [self cursorBackupWorkspaceNames]) {
        addName(name);
    }
    for (NSString *name in [self cursorWorkspaceStorageNames]) {
        addName(name);
    }
    /* Prefer longer names first so "meobrowser" wins over accidental short hits. */
    [names sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (a.length == b.length) {
            return [a caseInsensitiveCompare:b];
        }
        return a.length > b.length ? NSOrderedAscending : NSOrderedDescending;
    }];
    cached = [names copy];
    return cached;
}

/** Unique windowsState geometry → folder name. Never uses frontmost/lastActive. */
- (NSString *)cursorUniqueWorkspaceNameForBounds:(CGRect)bounds {
    if (bounds.size.width < 200.0 || bounds.size.height < 150.0) {
        return nil;
    }
    const CGFloat tol = 4.0;
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (NSDictionary *entry in [self cursorWindowsStateFolderEntries]) {
        NSValue *rectVal = entry[@"rect"];
        NSString *name = entry[@"name"];
        if (!rectVal || name.length == 0) {
            continue;
        }
        CGRect r = NSRectToCGRect(rectVal.rectValue);
        if (fabs(r.origin.x - bounds.origin.x) <= tol &&
            fabs(r.origin.y - bounds.origin.y) <= tol &&
            fabs(r.size.width - bounds.size.width) <= tol &&
            fabs(r.size.height - bounds.size.height) <= tol) {
            if (![hits containsObject:name]) {
                [hits addObject:name];
            }
        }
    }
    return hits.count == 1 ? hits[0] : nil;
}

/**
 * Cursor AX titles are usually already `tab — workspace` or `workspace - tab`.
 * Parse against known folder names — stable per window, no focus heuristics.
 * Returns YES when workspace is identified.
 */
- (BOOL)cursorParseRawTitle:(NSString *)raw
                 knownNames:(NSArray<NSString *> *)knownNames
                 workspace:(NSString * _Nullable * _Nonnull)outWorkspace
                       tab:(NSString * _Nullable * _Nonnull)outTab {
    NSString *title =
        [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (title.length == 0 || knownNames.count == 0) {
        if (outWorkspace) {
            *outWorkspace = nil;
        }
        if (outTab) {
            *outTab = title;
        }
        return NO;
    }
    for (NSString *name in knownNames) {
        if ([title caseInsensitiveCompare:name] == NSOrderedSame) {
            if (outWorkspace) {
                *outWorkspace = name;
            }
            if (outTab) {
                *outTab = @"";
            }
            return YES;
        }
    }
    NSArray<NSString *> *seps = @[ @" — ", @" – ", @" - ", @" | " ];
    for (NSString *name in knownNames) {
        for (NSString *sep in seps) {
            NSString *suffix = [sep stringByAppendingString:name];
            if (title.length > suffix.length &&
                ([title hasSuffix:suffix] ||
                 [title.lowercaseString hasSuffix:suffix.lowercaseString])) {
                NSString *front = [[title substringToIndex:title.length - suffix.length]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (outWorkspace) {
                    *outWorkspace = name;
                }
                if (outTab) {
                    *outTab = front;
                }
                return YES;
            }
            NSString *prefix = [name stringByAppendingString:sep];
            if (title.length > prefix.length &&
                ([title hasPrefix:prefix] ||
                 [title.lowercaseString hasPrefix:prefix.lowercaseString])) {
                NSString *rest = [[title substringFromIndex:prefix.length]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (outWorkspace) {
                    *outWorkspace = name;
                }
                if (outTab) {
                    *outTab = rest;
                }
                return YES;
            }
        }
    }
    if (outWorkspace) {
        *outWorkspace = nil;
    }
    if (outTab) {
        *outTab = title;
    }
    return NO;
}

- (NSString *)cursorComposeWorkspace:(NSString *)workspace tab:(NSString *)tab {
    NSString *ws =
        [workspace stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *t =
        [tab stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([self title:t isGenericForAppName:@"Cursor"]) {
        t = @"";
    }
    if (ws.length == 0) {
        return t;
    }
    if (t.length == 0 || [t caseInsensitiveCompare:ws] == NSOrderedSame) {
        return ws;
    }
    return [NSString stringWithFormat:@"%@ - %@", ws, t];
}

- (NSDictionary<NSNumber *, NSString *> *)cursorAXWindowTitlesByWIDForPID:(pid_t)pid {
    CFArrayRef axWindows = [self axWindowsArrayForPID:pid];
    if (!axWindows) {
        return @{};
    }
    NSMutableDictionary<NSNumber *, NSString *> *out = [NSMutableDictionary dictionary];
    CFIndex count = CFArrayGetCount(axWindows);
    for (CFIndex i = 0; i < count; i++) {
        AXUIElementRef win = (AXUIElementRef)CFArrayGetValueAtIndex(axWindows, i);
        CGWindowID wid = [MLAXWindowHelper windowIDForAXWindow:win];
        if (wid == 0) {
            continue;
        }
        NSString *title = nil;
        if ([MLAXWindowHelper copyStringAttribute:kAXTitleAttribute fromElement:win into:&title] &&
            title.length > 0) {
            out[@(wid)] = title;
        }
    }
    return out;
}

/**
 * Build chip title for one Cursor window.
 * Priority:
 *  1) Parse this window's own AX title (`tab — project` / `project - tab` /
 *     bare project name from backupWorkspaces / workspaceStorage)
 *  2) Sticky windowID → workspace cache (never steal from another window)
 *  3) Unique bounds → folder (only when unambiguous)
 * Never uses frontmost / lastActive — those reshuffle titles on chip click.
 * Same window can switch folders; bare AX title of the new folder must refresh sticky.
 */
- (NSString *)cursorNormalizedTitleFromRaw:(NSString *)rawTitle
                                  windowID:(CGWindowID)windowID
                                    bounds:(CGRect)bounds
                                      path:(NSString *)path
                                  bundleID:(NSString *)bundleID {
    if (![self isCursorAppPath:path bundleID:bundleID]) {
        return rawTitle ?: @"";
    }
    NSString *raw = [self preferredTaskTitleFromWindowTitle:rawTitle ?: @"" appName:@"Cursor"];
    NSArray<NSString *> *known = [self cursorKnownWorkspaceNames];
    NSString *workspace = nil;
    NSString *tab = nil;
    BOOL parsed = [self cursorParseRawTitle:raw
                                 knownNames:known
                                 workspace:&workspace
                                       tab:&tab];
    if (parsed && workspace.length > 0 && windowID != 0) {
        /* Title names a workspace (incl. bare folder title after project switch). */
        self.cursorWorkspaceByWid[@(windowID)] = workspace;
    } else if (windowID != 0) {
        NSString *sticky = self.cursorWorkspaceByWid[@(windowID)];
        if (sticky.length > 0) {
            workspace = sticky;
            tab = raw.length > 0 ? raw : tab;
            /* If raw still embeds a (possibly different) known suffix/prefix, re-parse tab only. */
            NSString *parsedWs = nil;
            NSString *parsedTab = nil;
            if ([self cursorParseRawTitle:raw knownNames:known workspace:&parsedWs tab:&parsedTab]) {
                if (parsedWs.length > 0 &&
                    [parsedWs caseInsensitiveCompare:sticky] == NSOrderedSame) {
                    tab = parsedTab;
                } else if (parsedWs.length == 0) {
                    tab = parsedTab.length ? parsedTab : raw;
                } else {
                    /* Title clearly names another workspace — trust parse, refresh sticky. */
                    workspace = parsedWs;
                    tab = parsedTab;
                    self.cursorWorkspaceByWid[@(windowID)] = parsedWs;
                }
            } else {
                /*
                 * Sticky may be poisoned after a folder switch while AX only shows a tab.
                 * Re-check unique geometry; never keep sticky if bounds uniquely name another folder.
                 */
                NSString *unique = [self cursorUniqueWorkspaceNameForBounds:bounds];
                if (unique.length > 0 &&
                    [unique caseInsensitiveCompare:sticky] != NSOrderedSame) {
                    workspace = unique;
                    tab = raw;
                    self.cursorWorkspaceByWid[@(windowID)] = unique;
                }
            }
        } else {
            NSString *unique = [self cursorUniqueWorkspaceNameForBounds:bounds];
            if (unique.length > 0) {
                workspace = unique;
                tab = raw;
                self.cursorWorkspaceByWid[@(windowID)] = unique;
                NSString *parsedWs = nil;
                NSString *parsedTab = nil;
                if ([self cursorParseRawTitle:raw
                                   knownNames:known
                                   workspace:&parsedWs
                                         tab:&parsedTab] &&
                    parsedWs.length > 0 &&
                    [parsedWs caseInsensitiveCompare:unique] == NSOrderedSame) {
                    tab = parsedTab;
                }
            } else {
                tab = raw;
            }
        }
    } else {
        tab = raw;
    }
    return [self cursorComposeWorkspace:workspace tab:tab] ?: @"";
}

- (void)enrichCursorCompositeTitles:(NSMutableArray<MLTaskbarWindowInfo *> *)windows {
    if (windows.count == 0) {
        return;
    }
    BOOL axOK = AXIsProcessTrusted();
    NSMutableDictionary<NSNumber *, NSDictionary<NSNumber *, NSString *> *> *titlesByPid =
        [NSMutableDictionary dictionary];
    NSMutableString *debug = [NSMutableString string];
    [debug appendFormat:@"# %@ ax=%d\n", [NSDate date], axOK ? 1 : 0];

    for (MLTaskbarWindowInfo *w in windows) {
        if (![self isCursorAppPath:w.path bundleID:w.bundleID]) {
            continue;
        }
        NSString *raw = w.title;
        if (axOK && w.pid > 0 && w.windowID != 0) {
            NSDictionary<NSNumber *, NSString *> *byWid = titlesByPid[@(w.pid)];
            if (!byWid) {
                byWid = [self cursorAXWindowTitlesByWIDForPID:w.pid];
                titlesByPid[@(w.pid)] = byWid ?: @{};
            }
            NSString *ax = byWid[@(w.windowID)];
            if (ax.length > 0) {
                raw = ax;
            }
        }
        NSString *composed = [self cursorNormalizedTitleFromRaw:raw
                                                       windowID:w.windowID
                                                         bounds:w.bounds
                                                           path:w.path
                                                       bundleID:w.bundleID];
        NSString *sticky = w.windowID != 0 ? self.cursorWorkspaceByWid[@(w.windowID)] : nil;
        if (composed.length == 0) {
            [debug appendFormat:@"wid=%u raw=%@ sticky=%@ => (empty)\n",
                                (unsigned)w.windowID,
                                raw.length ? raw : @"-",
                                sticky.length ? sticky : @"-"];
            continue;
        }
        NSString *truncated = [self truncateTitle:composed];
        [debug appendFormat:@"wid=%u raw=%@ sticky=%@ => %@\n",
                            (unsigned)w.windowID,
                            raw.length ? raw : @"-",
                            sticky.length ? sticky : @"-",
                            truncated];
        if (![truncated isEqualToString:w.title]) {
            w.title = truncated;
            MLTaskbarWindowInfo *cached = self.lastSeenWindows[@(w.windowID)];
            if (cached && w.windowID != 0) {
                cached.title = truncated;
            }
        }
    }
    if (debug.length > 2) {
        [debug writeToFile:@"/tmp/meolaunch-cursor-titles.txt"
                atomically:YES
                  encoding:NSUTF8StringEncoding
                     error:NULL];
    }
}
- (void)beginPollAXWindowsCache {
    [self endPollAXWindowsCache];
    self.pollAXWindowsByPid = [NSMutableDictionary dictionary];
}
- (void)endPollAXWindowsCache {
    for (NSValue *v in self.pollAXWindowsByPid.allValues) {
        CFArrayRef arr = (CFArrayRef)v.pointerValue;
        if (arr) {
            CFRelease(arr);
        }
    }
    [self.pollAXWindowsByPid removeAllObjects];
    self.pollAXWindowsByPid = nil;
}
- (CFArrayRef)axWindowsArrayForPID:(pid_t)pid {
    if (pid <= 0 || !AXIsProcessTrusted()) {
        return NULL;
    }
    if (!self.pollAXWindowsByPid) {
        self.pollAXWindowsByPid = [NSMutableDictionary dictionary];
    }
    NSNumber *key = @(pid);
    NSValue *hit = self.pollAXWindowsByPid[key];
    if (hit) {
        return (CFArrayRef)hit.pointerValue;
    }
    AXUIElementRef appRef = AXUIElementCreateApplication(pid);
    if (!appRef) {
        return NULL;
    }
    CFTypeRef windowsRef = NULL;
    AXError err = AXUIElementCopyAttributeValue(appRef, kAXWindowsAttribute, &windowsRef);
    CFRelease(appRef);
    if (err != kAXErrorSuccess || !windowsRef || CFGetTypeID(windowsRef) != CFArrayGetTypeID()) {
        if (windowsRef) {
            CFRelease(windowsRef);
        }
        return NULL;
    }
    CFArrayRef arr = (CFArrayRef)windowsRef;
    CFRetain(arr);
    CFRelease(windowsRef);
    self.pollAXWindowsByPid[key] = [NSValue valueWithPointer:(const void *)arr];
    return arr;
}
- (void)enrichTitlesFromAccessibility:(NSMutableArray<MLTaskbarWindowInfo *> *)windows {
    if (!windows.count || !AXIsProcessTrusted()) {
        return;
    }

    NSMutableDictionary<NSNumber *, NSMutableArray<MLTaskbarWindowInfo *> *> *needByPid =
        [NSMutableDictionary dictionary];
    for (MLTaskbarWindowInfo *w in windows) {
        if (w.windowID == 0 || w.pid <= 0) {
            continue;
        }
        NSString *appName = [self appDisplayNameForPid:w.pid path:w.path];
        if (![self title:w.title isGenericForAppName:appName]) {
            continue;
        }
        NSNumber *key = @(w.pid);
        NSMutableArray<MLTaskbarWindowInfo *> *arr = needByPid[key];
        if (!arr) {
            arr = [NSMutableArray array];
            needByPid[key] = arr;
        }
        [arr addObject:w];
    }
    if (needByPid.count == 0) {
        return;
    }

    for (NSNumber *pidNum in needByPid) {
        pid_t pid = (pid_t)pidNum.intValue;
        CFArrayRef axWindows = [self axWindowsArrayForPID:pid];
        if (!axWindows) {
            continue;
        }

        NSMutableDictionary<NSNumber *, NSString *> *titleByWid = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *orphanTitles = [NSMutableArray array];
        CFIndex count = CFArrayGetCount(axWindows);
        for (CFIndex i = 0; i < count; i++) {
            AXUIElementRef win = (AXUIElementRef)CFArrayGetValueAtIndex(axWindows, i);
            CGWindowID wid = [MLAXWindowHelper windowIDForAXWindow:win];
            CFTypeRef titleRef = NULL;
            if (AXUIElementCopyAttributeValue(win, kAXTitleAttribute, &titleRef) != kAXErrorSuccess ||
                !titleRef) {
                continue;
            }
            if (CFGetTypeID(titleRef) == CFStringGetTypeID()) {
                NSString *raw = [(__bridge NSString *)titleRef copy];
                if (raw.length > 0) {
                    if (wid != 0) {
                        titleByWid[@(wid)] = raw;
                    } else {
                        /* SDL / some toolkits fail _AXUIElementGetWindow — keep title anyway. */
                        [orphanTitles addObject:raw];
                    }
                }
            }
            CFRelease(titleRef);
        }

        NSArray<MLTaskbarWindowInfo *> *need = needByPid[pidNum];
        NSString *appName = [self appDisplayNameForPid:pid path:need.firstObject.path];
        NSMutableArray<MLTaskbarWindowInfo *> *stillNeed = [NSMutableArray array];
        NSMutableSet<NSString *> *usedRaw = [NSMutableSet set];
        for (MLTaskbarWindowInfo *w in need) {
            NSString *ax = titleByWid[@(w.windowID)];
            if (ax.length == 0) {
                [stillNeed addObject:w];
                continue;
            }
            [usedRaw addObject:ax];
            NSString *doc = [self preferredTaskTitleFromWindowTitle:ax appName:appName];
            if (doc.length == 0) {
                doc = ax;
            }
            w.title = [self truncateTitle:doc];
            MLTaskbarWindowInfo *cached = self.lastSeenWindows[@(w.windowID)];
            if (cached) {
                cached.title = w.title;
            }
        }

        if (stillNeed.count == 0) {
            continue;
        }

        /* Fallback: wid map missed (common for SDL). Prefer a non-generic AX title. */
        NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithArray:orphanTitles];
        for (NSNumber *widKey in titleByWid) {
            NSString *t = titleByWid[widKey];
            if (t.length > 0 && ![usedRaw containsObject:t]) {
                [candidates addObject:t];
            }
        }
        NSString *best = nil;
        for (NSString *cand in candidates) {
            NSString *doc = [self preferredTaskTitleFromWindowTitle:cand appName:appName];
            if (doc.length == 0) {
                doc = cand;
            }
            if ([self title:doc isGenericForAppName:appName]) {
                continue;
            }
            if (!best || doc.length > best.length) {
                best = doc;
            }
        }
        if (best.length == 0 && stillNeed.count == 1) {
            /* Last resort: any AX title for the lone chip. */
            for (NSString *cand in candidates) {
                NSString *doc = [self preferredTaskTitleFromWindowTitle:cand appName:appName];
                if (doc.length == 0) {
                    doc = cand;
                }
                if (doc.length > 0) {
                    best = doc;
                    break;
                }
            }
        }
        if (best.length == 0) {
            continue;
        }
        NSString *finalTitle = [self truncateTitle:best];
        MLTaskbarWindowInfo *target = stillNeed.firstObject;
        if (stillNeed.count > 1) {
            /* Without a reliable wid map, only label the largest window chip. */
            CGFloat largestArea = -1;
            for (MLTaskbarWindowInfo *w in stillNeed) {
                CGFloat area = w.bounds.size.width * w.bounds.size.height;
                if (area > largestArea) {
                    largestArea = area;
                    target = w;
                }
            }
        }
        if (target) {
            target.title = finalTitle;
            MLTaskbarWindowInfo *cached = self.lastSeenWindows[@(target.windowID)];
            if (cached) {
                cached.title = finalTitle;
            }
        }
    }
}
- (BOOL)title:(NSString *)a matchesTitle:(NSString *)b {
    if (a.length == 0 && b.length == 0) {
        return YES;
    }
    if (a.length == 0 || b.length == 0) {
        return NO;
    }
    if ([a isEqualToString:b]) {
        return YES;
    }
    return [a hasPrefix:b] || [b hasPrefix:a];
}
- (NSString *)dedupeKeyForWindow:(MLTaskbarWindowInfo *)w {
    if (w.windowID != 0) {
        return [NSString stringWithFormat:@"id:%u", (unsigned)w.windowID];
    }
    return [NSString stringWithFormat:@"p:%d|%@|%@", (int)w.pid, w.path ?: @"", w.title ?: @""];
}
- (NSArray<MLTaskbarWindowInfo *> *)dedupeWindows:(NSArray<MLTaskbarWindowInfo *> *)windows {
    NSMutableDictionary<NSString *, MLTaskbarWindowInfo *> *byKey = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];

    for (MLTaskbarWindowInfo *w in windows) {
        if (!w) {
            continue;
        }
        NSString *key = [self dedupeKeyForWindow:w];
        /* Also collapse AX (windowID=0) onto a cached id entry with same path+title */
        if (w.windowID == 0 && w.path.length > 0) {
            for (MLTaskbarWindowInfo *seen in self.lastSeenWindows.allValues) {
                if (![seen.path isEqualToString:w.path]) {
                    continue;
                }
                if (![self title:seen.title matchesTitle:w.title] && w.title.length > 0 && seen.title.length > 0) {
                    continue;
                }
                if (seen.windowID != 0) {
                    key = [NSString stringWithFormat:@"id:%u", (unsigned)seen.windowID];
                    if (w.seenOrder == 0) {
                        w.seenOrder = seen.seenOrder;
                    }
                    if (CGRectIsEmpty(w.bounds) || CGRectEqualToRect(w.bounds, CGRectZero)) {
                        w.bounds = seen.bounds;
                    }
                    w.windowID = seen.windowID;
                    break;
                }
            }
        }

        MLTaskbarWindowInfo *existing = byKey[key];
        if (!existing) {
            byKey[key] = w;
            [order addObject:key];
            continue;
        }
        /* Prefer non-minimized; otherwise keep existing (stable). */
        if (existing.minimized && !w.minimized) {
            NSUInteger ord = existing.seenOrder > 0 ? existing.seenOrder : w.seenOrder;
            w.seenOrder = ord;
            byKey[key] = w;
        } else if (existing.seenOrder == 0 && w.seenOrder > 0) {
            existing.seenOrder = w.seenOrder;
        } else if (w.seenOrder > 0 && existing.seenOrder > 0) {
            existing.seenOrder = MIN(existing.seenOrder, w.seenOrder);
        }
    }

    NSMutableArray<MLTaskbarWindowInfo *> *out = [NSMutableArray arrayWithCapacity:order.count];
    for (NSString *key in order) {
        MLTaskbarWindowInfo *w = byKey[key];
        if (w) {
            [out addObject:w];
        }
    }
    return out;
}
- (MLTaskbarWindowInfo *)cachedWindowMatchingPath:(NSString *)path title:(NSString *)title {
    MLTaskbarWindowInfo *best = nil;
    for (MLTaskbarWindowInfo *seen in self.lastSeenWindows.allValues) {
        if (path.length > 0 && ![seen.path isEqualToString:path]) {
            continue;
        }
        if (title.length == 0) {
            if (!best) {
                best = seen;
            }
            continue;
        }
        if ([seen.title isEqualToString:title] ||
            (seen.title.length > 0 && [title hasPrefix:seen.title]) ||
            (title.length > 0 && [seen.title hasPrefix:title])) {
            return seen;
        }
        if (!best) {
            best = seen;
        }
    }
    return best;
}
- (void)rememberOnScreenWindows:(NSArray<MLTaskbarWindowInfo *> *)windows {
    for (MLTaskbarWindowInfo *w in windows) {
        if (w.minimized || w.windowID == 0) {
            continue;
        }
        NSNumber *key = @(w.windowID);
        /* While soft-hidden, keep the frozen pre-minimize frame (screen + restore). */
        if ([self.softState isSoftHiddenWindowID:w.windowID]) {
            continue;
        }
        MLTaskbarWindowInfo *prev = self.lastSeenWindows[key];
        MLTaskbarWindowInfo *stored = [self copyWindowInfo:w minimized:NO];
        if (prev && prev.seenOrder > 0) {
            stored.seenOrder = prev.seenOrder;
        } else if (w.seenOrder > 0) {
            stored.seenOrder = w.seenOrder;
        } else {
            stored.seenOrder = self.nextSeenOrder++;
        }
        w.seenOrder = stored.seenOrder;
        self.lastSeenWindows[key] = stored;
    }
    NSArray<NSNumber *> *keys = self.lastSeenWindows.allKeys;
    for (NSNumber *key in keys) {
        if ([self.softState isSoftHiddenWindowID:(CGWindowID)key.unsignedIntValue]) {
            continue; /* soft chips survive pid-map blips */
        }
        MLTaskbarWindowInfo *seen = self.lastSeenWindows[key];
        if (seen.pid > 0 && !self.pidPathMap[@(seen.pid)]) {
            [self.lastSeenWindows removeObjectForKey:key];
        }
    }
}
/**
 * Keep an off-screen lastSeen window as a minimized chip?
 * - AXMinimized → yes
 * - Still in kAXWindows but not on-screen → yes (MeoFind parks without AXMinimized)
 * - AX query failed / unavailable → best-effort keep substantial cached frame
 * - AX succeeded with empty (or wid absent) → closed; do NOT keep (Activity Monitor, etc.)
 * Closed WeChat chats linger in CG but drop out of AX → rejected when ax lists siblings.
 */
- (BOOL)shouldKeepOffscreenCached:(MLTaskbarWindowInfo *)cached
                         windowID:(NSNumber *)widNum
                            axMin:(NSSet<NSNumber *> *)axMin
                          axAlive:(NSSet<NSNumber *> *)axAlive
                        axQueryOK:(BOOL)axQueryOK {
    if (!widNum) {
        return NO;
    }
    if (axMin && [axMin containsObject:widNum]) {
        return YES;
    }
    if (axAlive && [axAlive containsObject:widNum]) {
        return YES;
    }
    if (!axQueryOK && cached) {
        CGRect b = cached.bounds;
        if (b.size.width >= 100.0 && b.size.height >= 80.0) {
            return YES;
        }
    }
    return NO;
}
- (void)appendMinimizedFromCacheAndOffscreenList:(CFArrayRef)all
                                            into:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                                   seenWindowIDs:(NSMutableSet<NSNumber *> *)seen
                                     withWindows:(NSMutableSet<NSString *> *)withWindows
                                             cap:(NSUInteger)cap {
    if (!all) {
        return;
    }

    NSMutableSet<NSNumber *> *offscreenIDs = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSValue *> *offscreenBounds = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *offscreenPid = [NSMutableDictionary dictionary];
    CFIndex count = CFArrayGetCount(all);
    for (CFIndex i = 0; i < count; i++) {
        CFDictionaryRef info = (CFDictionaryRef)CFArrayGetValueAtIndex(all, i);
        if (!info) {
            continue;
        }
        CFBooleanRef onScreenRef = CFDictionaryGetValue(info, kCGWindowIsOnscreen);
        if (onScreenRef && CFGetTypeID(onScreenRef) == CFBooleanGetTypeID() &&
            CFBooleanGetValue(onScreenRef)) {
            continue;
        }
        CFNumberRef layerRef = CFDictionaryGetValue(info, kCGWindowLayer);
        int layer = 0;
        if (layerRef) {
            CFNumberGetValue(layerRef, kCFNumberIntType, &layer);
        }
        if (layer != 0) {
            continue;
        }
        CFNumberRef winRef = CFDictionaryGetValue(info, kCGWindowNumber);
        CGWindowID wid = 0;
        if (winRef) {
            CFNumberGetValue(winRef, kCFNumberIntType, &wid);
        }
        if (wid == 0) {
            continue;
        }
        NSNumber *widNum = @(wid);
        [offscreenIDs addObject:widNum];

        CGRect bounds = CGRectZero;
        CFDictionaryRef boundsDict = CFDictionaryGetValue(info, kCGWindowBounds);
        if (boundsDict) {
            CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds);
        }
        offscreenBounds[widNum] = [NSValue valueWithRect:NSRectFromCGRect(bounds)];

        CFNumberRef pidRef = CFDictionaryGetValue(info, kCGWindowOwnerPID);
        pid_t pid = 0;
        if (pidRef) {
            CFNumberGetValue(pidRef, kCFNumberIntType, &pid);
        }
        if (pid > 0) {
            offscreenPid[widNum] = @(pid);
        }
    }

    NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *axMinByPid = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *axAliveByPid = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *axOKByPid = [NSMutableDictionary dictionary];

    for (NSNumber *widNum in self.lastSeenWindows.allKeys) {
        if (windows.count >= cap) {
            break;
        }
        if ([seen containsObject:widNum]) {
            continue; /* still on-screen */
        }
        if (![offscreenIDs containsObject:widNum]) {
            continue; /* not in CG off-screen list */
        }
        MLTaskbarWindowInfo *cached = self.lastSeenWindows[widNum];
        if (!cached || cached.path.length == 0) {
            continue;
        }
        if (cached.pid > 0 && !self.pidPathMap[@(cached.pid)]) {
            [self.lastSeenWindows removeObjectForKey:widNum];
            continue;
        }

        if ([self.softState isSoftHiddenWindowID:(CGWindowID)widNum.unsignedIntValue]) {
            MLTaskbarWindowInfo *w = [self copyWindowInfo:cached minimized:YES];
            NSRect rf = [self.softState restoreFrameForWindowID:(CGWindowID)widNum.unsignedIntValue];
            if (rf.size.width > 2.0 && rf.size.height > 2.0) {
                w.bounds = NSRectToCGRect(rf);
            }
            [windows addObject:w];
            [seen addObject:widNum];
            [withWindows addObject:w.path];
            continue;
        }

        NSNumber *pidKey = @(cached.pid);
        NSSet<NSNumber *> *axMin = axMinByPid[pidKey];
        if (!axMin) {
            axMin = [self axMinimizedWindowIDsForPID:cached.pid];
            axMinByPid[pidKey] = axMin ?: [NSSet set];
            axMin = axMinByPid[pidKey];
        }
        NSSet<NSNumber *> *axAlive = axAliveByPid[pidKey];
        BOOL axOK = axOKByPid[pidKey] != nil ? axOKByPid[pidKey].boolValue : NO;
        if (!axAlive) {
            BOOL qok = NO;
            axAlive = [self axAllWindowIDsForPID:cached.pid queryOK:&qok];
            axAliveByPid[pidKey] = axAlive ?: [NSSet set];
            axOKByPid[pidKey] = @(qok);
            axAlive = axAliveByPid[pidKey];
            axOK = qok;
        }
        if (![self shouldKeepOffscreenCached:cached
                                    windowID:widNum
                                       axMin:axMin
                                     axAlive:axAlive
                                   axQueryOK:axOK]) {
            continue;
        }

        MLTaskbarWindowInfo *w = [self copyWindowInfo:cached minimized:YES];
        NSValue *cgB = offscreenBounds[widNum];
        if (cgB) {
            CGRect qb = NSRectToCGRect(cgB.rectValue);
            if (qb.size.width >= 100.0 && qb.size.height >= 80.0) {
                w.bounds = qb;
            }
        }
        [windows addObject:w];
        [seen addObject:widNum];
        [withWindows addObject:w.path];
    }

    /*
     * Discover off-screen real windows never cached (e.g. opened already
     * miniaturized). Require AX membership so CG-only ghosts stay out.
     */
    for (NSNumber *widNum in offscreenIDs) {
        if (windows.count >= cap) {
            break;
        }
        if ([seen containsObject:widNum]) {
            continue;
        }
        NSNumber *pidNum = offscreenPid[widNum];
        if (!pidNum) {
            continue;
        }
        pid_t pid = (pid_t)pidNum.intValue;
        NSString *path = self.pidPathMap[pidNum];
        if (path.length == 0 || pid <= 0) {
            continue;
        }
        NSValue *cgB = offscreenBounds[widNum];
        CGRect bounds = cgB ? NSRectToCGRect(cgB.rectValue) : CGRectZero;
        if (bounds.size.width < 100.0 || bounds.size.height < 80.0) {
            continue;
        }

        NSNumber *pidKey = pidNum;
        NSSet<NSNumber *> *axMin = axMinByPid[pidKey];
        if (!axMin) {
            axMin = [self axMinimizedWindowIDsForPID:pid];
            axMinByPid[pidKey] = axMin ?: [NSSet set];
            axMin = axMinByPid[pidKey];
        }
        NSSet<NSNumber *> *axAlive = axAliveByPid[pidKey];
        if (!axAlive) {
            BOOL qok = NO;
            axAlive = [self axAllWindowIDsForPID:pid queryOK:&qok];
            axAliveByPid[pidKey] = axAlive ?: [NSSet set];
            axOKByPid[pidKey] = @(qok);
            axAlive = axAliveByPid[pidKey];
        }
        /* New discoveries require AX proof — never invent from CG alone. */
        if (axAlive.count == 0) {
            continue;
        }
        if (![axAlive containsObject:widNum] && ![axMin containsObject:widNum]) {
            continue;
        }

        MLTaskbarWindowInfo *w = [[MLTaskbarWindowInfo alloc] init];
        w.path = path;
        w.pid = pid;
        w.windowID = (CGWindowID)widNum.unsignedIntValue;
        w.title = @"";
        w.bounds = bounds;
        w.minimized = YES;
        w.seenOrder = self.nextSeenOrder++;
        [windows addObject:w];
        [seen addObject:widNum];
        [withWindows addObject:path];
        if (!self.lastSeenWindows[widNum]) {
            self.lastSeenWindows[widNum] = [self copyWindowInfo:w minimized:YES];
        }
    }
}
- (void)appendMinimizedWindowsFromAccessibility:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                                    withWindows:(NSMutableSet<NSString *> *)withWindows
                                            cap:(NSUInteger)cap {
    if (!AXIsProcessTrusted()) {
        return;
    }

    CGRect fallbackBounds = NSRectToCGRect(NSScreen.mainScreen.frame);
    /* Dedupe by windowID first. path+title only when title is non-empty (empty
       titles must not collapse MeoFind / Finder multi-window chips). */
    NSMutableSet<NSNumber *> *alreadyWIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *alreadyPathTitle = [NSMutableSet set];
    for (MLTaskbarWindowInfo *existing in windows) {
        if (existing.windowID != 0) {
            [alreadyWIDs addObject:@(existing.windowID)];
        }
        if (existing.minimized && existing.title.length > 0) {
            [alreadyPathTitle addObject:[NSString stringWithFormat:@"%@\n%@", existing.path ?: @"",
                                                                   existing.title ?: @""]];
        }
    }

    NSArray<NSNumber *> *pids = self.pidPathMap.allKeys;
    for (NSNumber *pidNum in pids) {
        if (windows.count >= cap) {
            break;
        }
        pid_t pid = (pid_t)pidNum.intValue;
        NSString *path = self.pidPathMap[pidNum];
        if (path.length == 0 || pid <= 0) {
            continue;
        }

        CFArrayRef axWindows = [self axWindowsArrayForPID:pid];
        if (!axWindows) {
            continue;
        }

        CFIndex count = CFArrayGetCount(axWindows);
        for (CFIndex i = 0; i < count && windows.count < cap; i++) {
            AXUIElementRef win = (AXUIElementRef)CFArrayGetValueAtIndex(axWindows, i);
            CFTypeRef minRef = NULL;
            Boolean isMin = false;
            if (AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute, &minRef) == kAXErrorSuccess && minRef) {
                if (CFGetTypeID(minRef) == CFBooleanGetTypeID()) {
                    isMin = CFBooleanGetValue((CFBooleanRef)minRef);
                }
                CFRelease(minRef);
            }
            if (!isMin) {
                continue;
            }

            NSString *title = @"";
            CFTypeRef titleRef = NULL;
            if (AXUIElementCopyAttributeValue(win, kAXTitleAttribute, &titleRef) == kAXErrorSuccess && titleRef) {
                if (CFGetTypeID(titleRef) == CFStringGetTypeID()) {
                    title = [self truncateTitle:(__bridge NSString *)titleRef];
                }
                CFRelease(titleRef);
            }

            CGWindowID wid = [MLAXWindowHelper windowIDForAXWindow:win];
            if (wid != 0 && [alreadyWIDs containsObject:@(wid)]) {
                continue;
            }
            if (title.length > 0) {
                NSString *dedupe = [NSString stringWithFormat:@"%@\n%@", path, title];
                if ([alreadyPathTitle containsObject:dedupe]) {
                    continue;
                }
            }

            /* Prefer cache by real window id — never glue a closed chat's stale id onto another window. */
            MLTaskbarWindowInfo *cached = (wid != 0) ? self.lastSeenWindows[@(wid)] : nil;
            if (!cached) {
                cached = [self cachedWindowMatchingPath:path title:title];
                /* Title-only match is for bounds hint only; don't reuse a different windowID. */
                if (cached && wid != 0 && cached.windowID != 0 && cached.windowID != wid) {
                    cached = nil;
                }
            }
            CGRect bounds = cached ? cached.bounds : fallbackBounds;
            if (wid == 0 && cached) {
                wid = cached.windowID;
            }
            if (wid != 0 && [alreadyWIDs containsObject:@(wid)]) {
                continue;
            }

            if ((!cached || CGRectIsEmpty(bounds)) && (CGRectEqualToRect(bounds, fallbackBounds) || !cached)) {
                CFTypeRef posRef = NULL;
                CFTypeRef sizeRef = NULL;
                CGPoint pos = CGPointZero;
                CGSize size = CGSizeZero;
                BOOL havePos = NO;
                BOOL haveSize = NO;
                if (AXUIElementCopyAttributeValue(win, kAXPositionAttribute, &posRef) == kAXErrorSuccess && posRef) {
                    havePos = AXValueGetValue((AXValueRef)posRef, (AXValueType)kAXValueCGPointType, &pos);
                    CFRelease(posRef);
                }
                if (AXUIElementCopyAttributeValue(win, kAXSizeAttribute, &sizeRef) == kAXErrorSuccess && sizeRef) {
                    haveSize = AXValueGetValue((AXValueRef)sizeRef, (AXValueType)kAXValueCGSizeType, &size);
                    CFRelease(sizeRef);
                }
                if (havePos && haveSize && size.width >= 2.0 && size.height >= 2.0) {
                    NSRect main = NSScreen.mainScreen.frame;
                    CGFloat cocoaY = NSMaxY(main) - pos.y - size.height;
                    bounds = CGRectMake(pos.x, cocoaY, size.width, size.height);
                }
            }

            MLTaskbarWindowInfo *w = [[MLTaskbarWindowInfo alloc] init];
            w.path = path;
            w.pid = pid;
            w.windowID = wid;
            w.title = title.length > 0 ? title : (cached.title ?: @"");
            w.bounds = bounds;
            w.minimized = YES;
            w.seenOrder = cached && cached.seenOrder > 0 ? cached.seenOrder : self.nextSeenOrder++;
            [windows addObject:w];
            if (wid != 0) {
                [alreadyWIDs addObject:@(wid)];
            }
            if (title.length > 0) {
                [alreadyPathTitle addObject:[NSString stringWithFormat:@"%@\n%@", path, title]];
            }
            [withWindows addObject:path];
        }
    }
}
- (NSSet<NSNumber *> *)axAllWindowIDsForPID:(pid_t)pid {
    BOOL ok = NO;
    return [self axAllWindowIDsForPID:pid queryOK:&ok];
}

- (NSSet<NSNumber *> *)axAllWindowIDsForPID:(pid_t)pid queryOK:(BOOL *)outOK {
    if (outOK) {
        *outOK = NO;
    }
    if (pid <= 0 || !AXIsProcessTrusted()) {
        return [NSSet set];
    }
    CFArrayRef axWindows = [self axWindowsArrayForPID:pid];
    if (!axWindows) {
        return [NSSet set];
    }
    if (outOK) {
        *outOK = YES;
    }
    NSMutableSet<NSNumber *> *out = [NSMutableSet set];
    CFIndex count = CFArrayGetCount(axWindows);
    for (CFIndex i = 0; i < count; i++) {
        AXUIElementRef win = (AXUIElementRef)CFArrayGetValueAtIndex(axWindows, i);
        CGWindowID wid = [MLAXWindowHelper windowIDForAXWindow:win];
        if (wid != 0) {
            [out addObject:@(wid)];
        }
    }
    return out;
}
- (void)removeCGGhostWindowsNotInAccessibility:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                                 seenWindowIDs:(NSMutableSet<NSNumber *> *)seen {
    if (!windows.count || !AXIsProcessTrusted()) {
        return;
    }
    NSMutableDictionary<NSNumber *, NSMutableArray<MLTaskbarWindowInfo *> *> *byPid =
        [NSMutableDictionary dictionary];
    for (MLTaskbarWindowInfo *w in windows) {
        if (w.windowID == 0 || w.pid <= 0 || w.minimized) {
            continue;
        }
        if ([self.softState isSoftHiddenWindowID:w.windowID]) {
            continue;
        }
        NSNumber *key = @(w.pid);
        NSMutableArray *arr = byPid[key];
        if (!arr) {
            arr = [NSMutableArray array];
            byPid[key] = arr;
        }
        [arr addObject:w];
    }
    if (byPid.count == 0) {
        return;
    }

    NSMutableSet<MLTaskbarWindowInfo *> *drop = [NSMutableSet set];
    for (NSNumber *pidNum in byPid) {
        BOOL axOK = NO;
        NSSet<NSNumber *> *axIDs = [self axAllWindowIDsForPID:(pid_t)pidNum.intValue queryOK:&axOK];
        if (!axOK) {
            continue; /* AX failed — don't purge */
        }
        /* Empty AX list with successful query → all CG-only rows for this pid are ghosts. */
        for (MLTaskbarWindowInfo *w in byPid[pidNum]) {
            if (![axIDs containsObject:@(w.windowID)]) {
                [drop addObject:w];
                [seen removeObject:@(w.windowID)];
                /* Never clear soft-hidden here — chip survival is SoftState's job. */
                if (![self.softState isSoftHiddenWindowID:w.windowID]) {
                    [self.lastSeenWindows removeObjectForKey:@(w.windowID)];
                }
            }
        }
    }
    if (drop.count > 0) {
        [windows removeObjectsInArray:drop.allObjects];
    }
}
- (NSSet<NSNumber *> *)axMinimizedWindowIDsForPID:(pid_t)pid {
    if (pid <= 0 || !AXIsProcessTrusted()) {
        return [NSSet set];
    }
    CFArrayRef axWindows = [self axWindowsArrayForPID:pid];
    if (!axWindows) {
        return [NSSet set];
    }
    NSMutableSet<NSNumber *> *out = [NSMutableSet set];
    CFIndex count = CFArrayGetCount(axWindows);
    for (CFIndex i = 0; i < count; i++) {
        AXUIElementRef win = (AXUIElementRef)CFArrayGetValueAtIndex(axWindows, i);
        CFTypeRef minRef = NULL;
        Boolean isMin = false;
        if (AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute, &minRef) == kAXErrorSuccess &&
            minRef) {
            if (CFGetTypeID(minRef) == CFBooleanGetTypeID()) {
                isMin = CFBooleanGetValue((CFBooleanRef)minRef);
            }
            CFRelease(minRef);
        }
        if (!isMin) {
            continue;
        }
        CGWindowID wid = [MLAXWindowHelper windowIDForAXWindow:win];
        if (wid != 0) {
            [out addObject:@(wid)];
        }
    }
    return out;
}
- (void)appendMinimizedFromCacheWhenVanished:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                               seenWindowIDs:(NSMutableSet<NSNumber *> *)seen
                                 withWindows:(NSMutableSet<NSString *> *)withWindows
                                         cap:(NSUInteger)cap
                                    aliveIDs:(NSSet<NSNumber *> *)aliveIDs {
    NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *axMinByPid = [NSMutableDictionary dictionary];

    for (NSNumber *widNum in self.lastSeenWindows.allKeys) {
        if (windows.count >= cap) {
            break;
        }
        if ([seen containsObject:widNum]) {
            continue;
        }
        MLTaskbarWindowInfo *cached = self.lastSeenWindows[widNum];
        if (!cached || cached.pid <= 0 || !self.pidPathMap[@(cached.pid)]) {
            continue;
        }
        /* Still present off-screen in CG — handled earlier */
        if ([aliveIDs containsObject:widNum]) {
            continue;
        }

        /* Our custom soft-minimize always keeps the chip. */
        if ([self.softState isSoftHiddenWindowID:(CGWindowID)widNum.unsignedIntValue]) {
            MLTaskbarWindowInfo *w = [self copyWindowInfo:cached minimized:YES];
            NSRect rf = [self.softState restoreFrameForWindowID:(CGWindowID)widNum.unsignedIntValue];
            if (rf.size.width > 2.0 && rf.size.height > 2.0) {
                w.bounds = NSRectToCGRect(rf);
            }
            [windows addObject:w];
            [seen addObject:widNum];
            if (w.path.length > 0) {
                [withWindows addObject:w.path];
            }
            continue;
        }

        /* Closed windows vanish from CG — only revive when AX still reports this
           window (minimized or alive). Do not revive because a sibling is min. */
        NSNumber *pidKey = @(cached.pid);
        NSSet<NSNumber *> *axMin = axMinByPid[pidKey];
        if (!axMin) {
            axMin = [self axMinimizedWindowIDsForPID:cached.pid];
            axMinByPid[pidKey] = axMin ?: [NSSet set];
            axMin = axMinByPid[pidKey];
        }
        if (![axMin containsObject:widNum]) {
            continue;
        }

        MLTaskbarWindowInfo *w = [self copyWindowInfo:cached minimized:YES];
        [windows addObject:w];
        [seen addObject:widNum];
        if (w.path.length > 0) {
            [withWindows addObject:w.path];
        }
    }
}
- (void)pruneClosedCachedWindows:(NSSet<NSNumber *> *)aliveIDs
                     onScreenIDs:(NSSet<NSNumber *> *)onScreenIDs {
    NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *axMinByPid = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *axAliveByPid = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *axOKByPid = [NSMutableDictionary dictionary];
    NSArray<NSNumber *> *keys = self.lastSeenWindows.allKeys;
    for (NSNumber *key in keys) {
        if ([self.softState isSoftHiddenWindowID:(CGWindowID)key.unsignedIntValue]) {
            continue; /* absolute soft protection */
        }
        if (onScreenIDs && [onScreenIDs containsObject:key]) {
            continue;
        }
        MLTaskbarWindowInfo *cached = self.lastSeenWindows[key];
        if (!cached || cached.pid <= 0 || !self.pidPathMap[@(cached.pid)]) {
            [self.lastSeenWindows removeObjectForKey:key];
            continue;
        }
        /* Gone from CG entirely and not soft → drop (unless AX still lists as min). */
        BOOL stillInCG = aliveIDs && [aliveIDs containsObject:key];
        NSNumber *pidKey = @(cached.pid);
        NSSet<NSNumber *> *axMin = axMinByPid[pidKey];
        if (!axMin) {
            axMin = [self axMinimizedWindowIDsForPID:cached.pid];
            axMinByPid[pidKey] = axMin ?: [NSSet set];
            axMin = axMinByPid[pidKey];
        }
        NSSet<NSNumber *> *axAlive = axAliveByPid[pidKey];
        BOOL axOK = axOKByPid[pidKey] != nil ? axOKByPid[pidKey].boolValue : NO;
        if (!axAlive) {
            BOOL qok = NO;
            axAlive = [self axAllWindowIDsForPID:cached.pid queryOK:&qok];
            axAliveByPid[pidKey] = axAlive ?: [NSSet set];
            axOKByPid[pidKey] = @(qok);
            axAlive = axAliveByPid[pidKey];
            axOK = qok;
        }
        if (stillInCG &&
            [self shouldKeepOffscreenCached:cached
                                  windowID:key
                                     axMin:axMin
                                   axAlive:axAlive
                                 axQueryOK:axOK]) {
            continue;
        }
        if (!stillInCG && [axMin containsObject:key]) {
            /* Minimized may vanish from CG briefly; AXMinimized keeps the chip. */
            continue;
        }
        [self.lastSeenWindows removeObjectForKey:key];
        [self.cursorWorkspaceByWid removeObjectForKey:key];
    }
}
- (void)pollWindows {
    [self pollWindowsWithOptions:MLPollOptionNone];
}
- (void)pollWindowsWithOptions:(MLPollOptions)options {
    /* Always scope AX windows cache for this poll so Fast-path helpers cannot retain forever. */
    [self beginPollAXWindowsCache];
    if ((options & MLPollOptionSkipPidRebuild) == 0) {
        [self rebuildPidMapFromWorkspace];
    }
    NSArray<NSString *> *runningPaths = [self orderedRunningPaths];

    NSMutableArray<MLTaskbarWindowInfo *> *windows = [NSMutableArray array];
    NSMutableSet<NSString *> *withWindows = [NSMutableSet set];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];

    NSUInteger screenCount = MAX(1u, (NSUInteger)NSScreen.screens.count);
    NSUInteger perScreen = self.maxWindowEntries > 0 ? self.maxWindowEntries : MLTaskbarMaxWindowEntries;
    NSUInteger cap = perScreen * screenCount;

    if (options == MLPollOptionNone) {
        [self.windowCensus refreshWindowLists];
    }

    CFArrayRef onScreen = [self.windowCensus cachedOnScreenWindowListRefreshingIfNeeded:NO];
    [self appendOnScreenWindowsFromList:onScreen
                                   into:windows
                          seenWindowIDs:seen
                            withWindows:withWindows
                                    cap:cap];

    if ((options & MLPollOptionSkipGhostSweep) == 0) {
        [self removeCGGhostWindowsNotInAccessibility:windows seenWindowIDs:seen];
    }

    NSSet<NSNumber *> *onScreenIDs = [seen copy];

    if ((options & MLPollOptionSkipTitleEnrich) == 0) {
        [self enrichTitlesFromAccessibility:windows];
        [self enrichCursorCompositeTitles:windows];
    }

    [self rememberOnScreenWindows:windows];

    CFArrayRef all = [self.windowCensus cachedAllWindowListRefreshingIfNeeded:NO];
    [self appendMinimizedFromCacheAndOffscreenList:all
                                              into:windows
                                     seenWindowIDs:seen
                                       withWindows:withWindows
                                               cap:cap];

    NSMutableSet<NSNumber *> *aliveIDs = [NSMutableSet setWithSet:seen];
    if (all) {
        CFIndex count = CFArrayGetCount(all);
        for (CFIndex i = 0; i < count; i++) {
            CFDictionaryRef info = (CFDictionaryRef)CFArrayGetValueAtIndex(all, i);
            CFNumberRef winRef = info ? CFDictionaryGetValue(info, kCGWindowNumber) : NULL;
            CGWindowID wid = 0;
            if (winRef) {
                CFNumberGetValue(winRef, kCFNumberIntType, &wid);
            }
            if (wid != 0) {
                [aliveIDs addObject:@(wid)];
            }
        }
    }

    [self appendSoftMinimizedWindows:windows
                       seenWindowIDs:seen
                         withWindows:withWindows
                                 cap:cap];

    [self appendMinimizedFromCacheWhenVanished:windows
                                 seenWindowIDs:seen
                                   withWindows:withWindows
                                           cap:cap
                                      aliveIDs:aliveIDs];

    if ((options & MLPollOptionSkipAXMinimizedBackup) == 0) {
        [self appendMinimizedWindowsFromAccessibility:windows withWindows:withWindows cap:cap];
        if ((options & MLPollOptionSkipTitleEnrich) == 0) {
            [self enrichTitlesFromAccessibility:windows];
            [self enrichCursorCompositeTitles:windows];
        }
    }

    [self pruneClosedCachedWindows:aliveIDs onScreenIDs:onScreenIDs];
    [self trimLastSeenWindowsIfNeeded];

    NSArray<MLTaskbarWindowInfo *> *deduped = [self dedupeWindows:windows];

    MLRunningAppsSnapshot *snap = [[MLRunningAppsSnapshot alloc] init];
    snap.runningAppPaths = runningPaths;
    snap.pathsWithVisibleWindows = [withWindows copy];
    snap.windows = deduped;
    snap.pidToPath = [self.pidPathMap copy];

    NSString *fp = [self fingerprintForPaths:runningPaths windows:deduped];
    if ([fp isEqualToString:self.lastFingerprint]) {
        self.snapshot = snap;
        /* Keep census in sync even when snapshot fingerprint is unchanged. */
        self.lastCensusToken = [self computeWindowCensusToken];
        [self endPollAXWindowsCache];
        [self updateFocusPollTimer];
        return;
    }
    [self publishSnapshot:snap fingerprint:fp];
    self.lastCensusToken = [self computeWindowCensusToken];
    [self endPollAXWindowsCache];
}
- (void)appendSoftMinimizedWindows:(NSMutableArray<MLTaskbarWindowInfo *> *)windows
                     seenWindowIDs:(NSMutableSet<NSNumber *> *)seen
                       withWindows:(NSMutableSet<NSString *> *)withWindows
                               cap:(NSUInteger)cap {
    for (MLWindowSoftRecord *rec in self.softState.allRecords) {
        if (windows.count >= cap) {
            break;
        }
        NSNumber *widNum = @(rec.windowID);
        if ([seen containsObject:widNum]) {
            continue;
        }
        MLTaskbarWindowInfo *cached = self.lastSeenWindows[widNum];
        MLTaskbarWindowInfo *w = nil;
        if (cached) {
            w = [self copyWindowInfo:cached minimized:YES];
        } else {
            w = [[MLTaskbarWindowInfo alloc] init];
            w.windowID = rec.windowID;
            w.pid = rec.pid;
            w.path = rec.path;
            w.title = rec.title ?: @"";
            w.seenOrder = rec.seenOrder;
            w.minimized = YES;
        }
        if (w.path.length == 0) {
            continue;
        }
        if (rec.restoreFrameCocoa.size.width > 2.0) {
            w.bounds = NSRectToCGRect(rec.restoreFrameCocoa);
        }
        if (rec.seenOrder > 0) {
            w.seenOrder = rec.seenOrder;
        }
        w.minimized = YES;
        [windows addObject:w];
        [seen addObject:widNum];
        [withWindows addObject:w.path];
        /* Ensure lastSeen keeps affinity for later polls. */
        if (!self.lastSeenWindows[widNum]) {
            self.lastSeenWindows[widNum] = [self copyWindowInfo:w minimized:YES];
        }
    }
}

@end
