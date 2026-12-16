#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const MLCursorActivityDidChangeNotification;
/** Posted on the main queue when a Busy label becomes Idle (turn finished). */
FOUNDATION_EXPORT NSNotificationName const MLCursorTurnEndedNotification;

FOUNDATION_EXPORT NSString * const MLCursorTurnEndedLabelKey;
FOUNDATION_EXPORT NSString * const MLCursorTurnEndedOutcomeKey;
FOUNDATION_EXPORT NSString * const MLCursorTurnEndedWindowIDsKey;

typedef NS_ENUM(NSInteger, MLCursorTurnOutcome) {
    MLCursorTurnOutcomeSuccess = 0,
    MLCursorTurnOutcomeError,
    MLCursorTurnOutcomeCancelled,
};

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
 *
 * Turn-end attention: Busy→Idle edge emits `MLCursorTurnEndedNotification` and
 * keeps a short-lived per-label outcome for chip flash (success / error).
 */
@interface MLCursorActivityMonitor : NSObject

- (BOOL)isBusyForWindowTitle:(nullable NSString *)title;
/** Title match, then CGWindowID → windowsState folder mapping. */
- (BOOL)isBusyForWindowID:(CGWindowID)windowID title:(nullable NSString *)title;

/**
 * Best-effort project label for a Cursor window chip (lowercase).
 * Returns nil when mapping is ambiguous / unavailable.
 */
- (nullable NSString *)matchedLabelForWindowID:(CGWindowID)windowID
                                        title:(nullable NSString *)title;

/**
 * Recent Busy→Idle outcome for a chip, if still within the attention window.
 * Returns YES and fills `outcome` when an attention flash should show.
 */
- (BOOL)attentionOutcomeForWindowID:(CGWindowID)windowID
                              title:(nullable NSString *)title
                            outcome:(nullable MLCursorTurnOutcome *)outcome
                        expiresAt:(nullable NSTimeInterval *)expiresAt;

/**
 * Any still-active attention outcome (single-chip fallback when title/wid
 * mapping fails). Prefer `attentionOutcomeForWindowID:title:outcome:`.
 */
- (BOOL)anyAttentionOutcome:(nullable MLCursorTurnOutcome *)outcome
                  expiresAt:(nullable NSTimeInterval *)expiresAt;

/** Dismiss attention flash for the label matched by this window (click). */
- (void)clearAttentionForWindowID:(CGWindowID)windowID title:(nullable NSString *)title;

@property (nonatomic, assign, readonly) BOOL hasAnyBusy;
/// Lowercased open project labels (diagnostics).
@property (copy, readonly) NSSet<NSString *> *openLabels;
/// Lowercased labels with an active turn / tool call.
@property (copy, readonly) NSSet<NSString *> *busyLabels;
/// CGWindowIDs whose folder label is currently Busy (empty-title fallback).
@property (copy, readonly) NSSet<NSNumber *> *busyWindowIDs;
/// YES while any label still has an active attention window.
@property (nonatomic, assign, readonly) BOOL hasAnyAttention;

- (void)start;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
