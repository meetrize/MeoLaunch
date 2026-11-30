#import "MLCountdownMenuController.h"

#import "MLCountdownEditorWindow.h"
#import "MLCountdownFormatter.h"
#import "MLCountdownMenuRowView.h"
#import "MLCountdownStore.h"
#import "MLStrings.h"

static const NSInteger kMLCountdownDynamicTag = 2500;
static const NSInteger kMLCountdownHeaderTag = 2501;
static const CGFloat kMLCountdownRowWidth = 280;
static const CGFloat kMLCountdownRowHeight = 24;

@implementation MLCountdownMenuController

- (instancetype)initWithStore:(MLCountdownStore *)store
                       editor:(MLCountdownEditorWindow *)editor {
    self = [super init];
    if (self) {
        _store = store;
        _editor = editor;
    }
    return self;
}

- (void)removeDynamicItemsFromMenu:(NSMenu *)menu {
    for (NSInteger i = (NSInteger)menu.numberOfItems - 1; i >= 0; i--) {
        NSMenuItem *it = [menu itemAtIndex:i];
        if (it.tag == kMLCountdownDynamicTag || it.tag == kMLCountdownHeaderTag) {
            [menu removeItemAtIndex:i];
        }
    }
}

- (NSArray<MLCountdownItem *> *)sortedItems {
    NSDate *now = [NSDate date];
    NSArray<MLCountdownItem *> *all = self.store.items ?: @[];
    return [all sortedArrayUsingComparator:^NSComparisonResult(MLCountdownItem *a, MLCountdownItem *b) {
        BOOL ae = [a isExpiredAtDate:now];
        BOOL be = [b isExpiredAtDate:now];
        if (ae != be) {
            return ae ? NSOrderedDescending : NSOrderedAscending;
        }
        return [a.dueAt compare:b.dueAt];
    }];
}

- (void)rebuildSectionInMenu:(NSMenu *)menu {
    if (!menu || !self.addCountdownItem) {
        return;
    }
    [self removeDynamicItemsFromMenu:menu];

    NSInteger insertAt = [menu indexOfItem:self.addCountdownItem];
    if (insertAt < 0) {
        return;
    }

    NSArray<MLCountdownItem *> *items = [self sortedItems];
    NSDate *now = [NSDate date];

    if (items.count > 0) {
        NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"countdown.menu.section"]
                                                        action:nil
                                                 keyEquivalent:@""];
        header.enabled = NO;
        header.tag = kMLCountdownHeaderTag;
        [menu insertItem:header atIndex:insertAt];
        insertAt++;
    }

    for (MLCountdownItem *item in items) {
        BOOL expired = [item isExpiredAtDate:now];
        NSString *remaining = [MLCountdownFormatter remainingStringForItem:item atDate:now];
        NSString *tip = [MLCountdownFormatter dueTooltipForItem:item];

        NSMenuItem *rowItem = [[NSMenuItem alloc] initWithTitle:item.title ?: @""
                                                         action:@selector(countdownRowClicked:)
                                                  keyEquivalent:@""];
        rowItem.target = self;
        rowItem.tag = kMLCountdownDynamicTag;
        rowItem.representedObject = item.itemId;
        rowItem.toolTip = tip;

        MLCountdownMenuRowView *row =
            [[MLCountdownMenuRowView alloc] initWithFrame:NSMakeRect(0, 0, kMLCountdownRowWidth, kMLCountdownRowHeight)];
        row.itemId = item.itemId;
        row.expired = expired;
        row.target = self;
        row.action = @selector(countdownRowClicked:);
        row.moreAction = @selector(countdownMoreClicked:);
        [row setPillTitle:item.title remaining:remaining];
        row.toolTip = tip;
        rowItem.view = row;

        [menu insertItem:rowItem atIndex:insertAt];
        insertAt++;
    }
}

- (NSString *)itemIdFromSender:(id)sender {
    if ([sender isKindOfClass:[MLCountdownMenuRowView class]]) {
        return [(MLCountdownMenuRowView *)sender itemId];
    }
    if ([sender isKindOfClass:[NSMenuItem class]]) {
        id obj = [(NSMenuItem *)sender representedObject];
        if ([obj isKindOfClass:[NSString class]]) {
            return (NSString *)obj;
        }
    }
    return nil;
}

- (void)countdownRowClicked:(id)sender {
    NSString *itemId = [self itemIdFromSender:sender];
    if (itemId.length == 0) {
        return;
    }
    MLCountdownItem *item = [self.store itemWithId:itemId];
    if (!item) {
        return;
    }
    /* Defer until status menu dismisses. */
    MLCountdownEditorWindow *editor = self.editor;
    dispatch_async(dispatch_get_main_queue(), ^{
        [editor showEditItem:item];
    });
}

- (void)countdownMoreClicked:(id)sender {
    NSString *itemId = [self itemIdFromSender:sender];
    MLCountdownItem *item = [self.store itemWithId:itemId];
    if (!item || ![sender isKindOfClass:[NSView class]]) {
        return;
    }
    NSView *row = (NSView *)sender;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"countdown.menu.edit"]
                                                  action:@selector(countdownRowClicked:)
                                           keyEquivalent:@""];
    edit.target = self;
    edit.representedObject = itemId;
    [menu addItem:edit];

    NSString *toggleTitle = item.showInMenuBar
                                ? [MLStrings t:@"countdown.menu.hide_from_menubar"]
                                : [MLStrings t:@"countdown.menu.show_in_menubar"];
    NSMenuItem *toggle = [[NSMenuItem alloc] initWithTitle:toggleTitle
                                                    action:@selector(countdownToggleMenuBar:)
                                             keyEquivalent:@""];
    toggle.target = self;
    toggle.representedObject = itemId;
    [menu addItem:toggle];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *del = [[NSMenuItem alloc] initWithTitle:[MLStrings t:@"countdown.menu.delete"]
                                                 action:@selector(countdownDelete:)
                                          keyEquivalent:@""];
    del.target = self;
    del.representedObject = itemId;
    [menu addItem:del];

    NSPoint p = NSMakePoint(NSMaxX(row.bounds) - 4, NSMinY(row.bounds));
    [menu popUpMenuPositioningItem:nil atLocation:p inView:row];
}

- (void)countdownToggleMenuBar:(id)sender {
    NSString *itemId = [self itemIdFromSender:sender];
    MLCountdownItem *item = [self.store itemWithId:itemId];
    if (!item) {
        return;
    }
    MLCountdownItem *updated = [item copy];
    updated.showInMenuBar = !item.showInMenuBar;
    if (![self.store updateItem:updated] && updated.showInMenuBar) {
        NSLog(@"[MeoLaunch] countdown menubar toggle failed (cap?)");
    }
}

- (void)countdownDelete:(id)sender {
    NSString *itemId = [self itemIdFromSender:sender];
    if (itemId.length == 0) {
        return;
    }
    [self.store removeItemWithId:itemId];
}

@end
