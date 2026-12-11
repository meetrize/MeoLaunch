#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const MLCursorActivityDidChangeNotification;

/**
 * Detects in-progress Cursor agent work.
 *
 * Cursor windows are titled `<project> - <file>`; the project label is read
 * from each extension-host's `CURSOR_WORKSPACE_LABEL` env var.
 *
 * Primary busy signal (Cursor unified Agent UI / NAL):
 *   `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`
 *   → `cursorDiskKV.composerData:*` (`unfinishedRunAt` / `generatingBubbleIds` /
 *   `chatGenerationUUID` / recent checkpoint), optionally confirmed by
 *   `bubbleId:*` tool rows with `status=loading`.
 *   Workspace label: prefer `workspaceIdentifier.uri.path`; when empty (Cursor
 *   3.30+ NAL), map `composerHeaders.workspaceId` via
 *   `ItemTable.workspaceMetadata.entries` or `workspaceStorage/<id>/workspace.json`.
 *
 * Chip mapping (Cursor 3.30+ often has empty CG/AX titles):
 *   also match `CGWindowID` → `windowsState` folder bounds in `storage.json`.
 *
 * Legacy / side channels (still used when present):
 *   `~/.cursor/projects/<slug>/agent-transcripts/...jsonl`, agent-tools,
 *   terminals, AgentStores WAL growth.
 */
@interface MLCursorActivityMonitor : NSObject

- (BOOL)isBusyForWindowTitle:(nullable NSString *)title;
/** Title match, then CGWindowID → windowsState folder mapping. */
- (BOOL)isBusyForWindowID:(CGWindowID)windowID title:(nullable NSString *)title;

@property (nonatomic, assign, readonly) BOOL hasAnyBusy;
/// Lowercased open project labels (diagnostics).
@property (copy, readonly) NSSet<NSString *> *openLabels;
/// Lowercased labels with an active turn / tool call.
@property (copy, readonly) NSSet<NSString *> *busyLabels;
/// CGWindowIDs whose folder label is currently Busy (empty-title fallback).
@property (copy, readonly) NSSet<NSNumber *> *busyWindowIDs;

- (void)start;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
