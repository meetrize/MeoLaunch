#import "MLCountdownEditorWindow.h"

#import "MLCountdownStore.h"
#import "MLStrings.h"

#import <UserNotifications/UserNotifications.h>

@interface MLCountdownEditorFormView : NSView
@end
@implementation MLCountdownEditorFormView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface MLCountdownEditorWindow ()
@property (nonatomic, weak) MLCountdownStore *store;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy, nullable) NSString *editingItemId;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *titleField;
@property (nonatomic, strong) NSTextField *dueLabel;
@property (nonatomic, strong) NSDatePicker *duePicker;
@property (nonatomic, strong) NSTextField *repeatLabel;
@property (nonatomic, strong) NSPopUpButton *repeatPopup;
@property (nonatomic, strong) NSButton *showInMenuBarCheckbox;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSButton *saveBtn;
@property (nonatomic, strong) NSButton *cancelBtn;
@property (nonatomic, strong) NSButton *deleteBtn;
@end

@implementation MLCountdownEditorWindow

static const CGFloat kWinW = 420;
static const CGFloat kWinH = 280;
static const CGFloat kPad = 20;
static const CGFloat kLabelW = 100;

- (instancetype)initWithStore:(MLCountdownStore *)store {
    self = [super init];
    if (self) {
        _store = store;
    }
    return self;
}

- (void)ensureWindow {
    if (self.window) {
        return;
    }
    NSRect rect = NSMakeRect(0, 0, kWinW, kWinH);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:rect
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    w.level = NSStatusWindowLevel + 1;
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    MLCountdownEditorFormView *form = [[MLCountdownEditorFormView alloc] initWithFrame:NSMakeRect(0, 0, kWinW, kWinH)];
    form.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    w.contentView = form;

    CGFloat y = kPad;
    CGFloat fieldX = kPad + kLabelW + 8;
    CGFloat fieldW = kWinW - fieldX - kPad;

    self.titleLabel = [self makeLabel];
    self.titleLabel.frame = NSMakeRect(kPad, y + 2, kLabelW, 20);
    [form addSubview:self.titleLabel];
    self.titleField = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW, 24)];
    self.titleField.placeholderString = @"";
    [form addSubview:self.titleField];
    y += 36;

    self.dueLabel = [self makeLabel];
    self.dueLabel.frame = NSMakeRect(kPad, y + 4, kLabelW, 20);
    [form addSubview:self.dueLabel];
    self.duePicker = [[NSDatePicker alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW, 28)];
    self.duePicker.datePickerStyle = NSDatePickerStyleTextFieldAndStepper;
    self.duePicker.datePickerElements =
        NSDatePickerElementFlagYearMonthDay | NSDatePickerElementFlagHourMinute;
    self.duePicker.timeZone = [NSTimeZone localTimeZone];
    [form addSubview:self.duePicker];
    y += 40;

    self.repeatLabel = [self makeLabel];
    self.repeatLabel.frame = NSMakeRect(kPad, y + 2, kLabelW, 20);
    [form addSubview:self.repeatLabel];
    self.repeatPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW, 26)
                                                  pullsDown:NO];
    [form addSubview:self.repeatPopup];
    y += 36;

    self.showInMenuBarCheckbox = [NSButton checkboxWithTitle:@""
                                                      target:nil
                                                      action:nil];
    self.showInMenuBarCheckbox.frame = NSMakeRect(fieldX, y, fieldW, 24);
    [form addSubview:self.showInMenuBarCheckbox];
    y += 32;

    self.hintLabel = [self makeLabel];
    self.hintLabel.textColor = [NSColor secondaryLabelColor];
    self.hintLabel.font = [NSFont systemFontOfSize:11];
    self.hintLabel.frame = NSMakeRect(kPad, y, kWinW - 2 * kPad, 32);
    self.hintLabel.maximumNumberOfLines = 2;
    [form addSubview:self.hintLabel];

    CGFloat btnY = kWinH - kPad - 28;
    self.cancelBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(cancel:)];
    self.cancelBtn.bezelStyle = NSBezelStyleRounded;
    self.cancelBtn.frame = NSMakeRect(kWinW - kPad - 90, btnY, 90, 28);
    [form addSubview:self.cancelBtn];

    self.saveBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(save:)];
    self.saveBtn.bezelStyle = NSBezelStyleRounded;
    self.saveBtn.keyEquivalent = @"\r";
    self.saveBtn.frame = NSMakeRect(kWinW - kPad - 90 - 8 - 90, btnY, 90, 28);
    [form addSubview:self.saveBtn];

    self.deleteBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(deleteItem:)];
    self.deleteBtn.bezelStyle = NSBezelStyleRounded;
    self.deleteBtn.frame = NSMakeRect(kPad, btnY, 90, 28);
    [form addSubview:self.deleteBtn];

    self.window = w;
    [self reloadLocalizedStrings];
}

- (NSTextField *)makeLabel {
    NSTextField *t = [[NSTextField alloc] initWithFrame:NSZeroRect];
    t.editable = NO;
    t.bordered = NO;
    t.drawsBackground = NO;
    t.font = [NSFont systemFontOfSize:13];
    return t;
}

- (void)reloadLocalizedStrings {
    self.window.title = self.editingItemId
                            ? [MLStrings t:@"countdown.editor.title_edit"]
                            : [MLStrings t:@"countdown.editor.title_new"];
    self.titleLabel.stringValue = [MLStrings t:@"countdown.editor.name"];
    self.titleField.placeholderString = [MLStrings t:@"countdown.editor.name_placeholder"];
    self.dueLabel.stringValue = [MLStrings t:@"countdown.editor.due"];
    self.repeatLabel.stringValue = [MLStrings t:@"countdown.editor.repeat"];
    self.showInMenuBarCheckbox.title = [MLStrings t:@"countdown.editor.show_in_menubar"];
    self.saveBtn.title = [MLStrings t:@"countdown.editor.save"];
    self.cancelBtn.title = [MLStrings t:@"countdown.editor.cancel"];
    self.deleteBtn.title = [MLStrings t:@"countdown.editor.delete"];

    NSInteger selected = self.repeatPopup.indexOfSelectedItem;
    [self.repeatPopup removeAllItems];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.none"]];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.daily"]];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.weekly"]];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.monthly"]];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.yearly"]];
    [self.repeatPopup addItemWithTitle:[MLStrings t:@"countdown.repeat.weekdays"]];
    if (selected >= 0 && selected < self.repeatPopup.numberOfItems) {
        [self.repeatPopup selectItemAtIndex:selected];
    }
}

- (MLCountdownRepeatRule)repeatRuleFromPopup {
    switch (self.repeatPopup.indexOfSelectedItem) {
        case 1:
            return MLCountdownRepeatDaily;
        case 2:
            return MLCountdownRepeatWeekly;
        case 3:
            return MLCountdownRepeatMonthly;
        case 4:
            return MLCountdownRepeatYearly;
        case 5:
            return MLCountdownRepeatWeekdays;
        default:
            return MLCountdownRepeatNone;
    }
}

- (void)selectPopupForRepeatRule:(MLCountdownRepeatRule)rule {
    NSInteger idx = 0;
    if ([rule isEqualToString:MLCountdownRepeatDaily]) {
        idx = 1;
    } else if ([rule isEqualToString:MLCountdownRepeatWeekly]) {
        idx = 2;
    } else if ([rule isEqualToString:MLCountdownRepeatMonthly]) {
        idx = 3;
    } else if ([rule isEqualToString:MLCountdownRepeatYearly]) {
        idx = 4;
    } else if ([rule isEqualToString:MLCountdownRepeatWeekdays]) {
        idx = 5;
    }
    [self.repeatPopup selectItemAtIndex:idx];
}

- (NSDate *)defaultDueDate {
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDate *tomorrow = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:[NSDate date] options:0];
    NSDateComponents *dc = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                  fromDate:tomorrow];
    dc.hour = 9;
    dc.minute = 0;
    dc.second = 0;
    return [cal dateFromComponents:dc] ?: tomorrow;
}

/** If weekdays + weekend, snap to next Monday same time. Returns YES if corrected. */
- (BOOL)snapWeekdaysIfNeeded:(NSDate **)ioDate {
    if (!ioDate || !*ioDate) {
        return NO;
    }
    if (![[self repeatRuleFromPopup] isEqualToString:MLCountdownRepeatWeekdays]) {
        return NO;
    }
    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone localTimeZone];
    NSDate *d = *ioDate;
    for (NSUInteger i = 0; i < 8; i++) {
        NSInteger weekday = [cal component:NSCalendarUnitWeekday fromDate:d];
        if (weekday != 1 && weekday != 7) {
            break;
        }
        d = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:d options:0];
    }
    if ([d isEqualToDate:*ioDate]) {
        return NO;
    }
    *ioDate = d;
    return YES;
}

- (void)showNew {
    [self ensureWindow];
    self.editingItemId = nil;
    self.deleteBtn.hidden = YES;
    self.titleField.stringValue = @"";
    self.duePicker.dateValue = [self defaultDueDate];
    [self selectPopupForRepeatRule:MLCountdownRepeatNone];
    self.showInMenuBarCheckbox.state = NSControlStateValueOn;
    self.hintLabel.stringValue = @"";
    [self reloadLocalizedStrings];
    [self present];
}

- (void)showEditItem:(MLCountdownItem *)item {
    [self ensureWindow];
    if (!item) {
        [self showNew];
        return;
    }
    self.editingItemId = item.itemId;
    self.deleteBtn.hidden = NO;
    self.titleField.stringValue = item.title ?: @"";
    self.duePicker.dateValue = item.dueAt ?: [self defaultDueDate];
    [self selectPopupForRepeatRule:item.repeatRule ?: MLCountdownRepeatNone];
    self.showInMenuBarCheckbox.state =
        item.showInMenuBar ? NSControlStateValueOn : NSControlStateValueOff;
    self.hintLabel.stringValue = @"";
    [self reloadLocalizedStrings];
    [self present];
}

- (void)present {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *w = self.window;
        [w center];
        [w orderFrontRegardless];
        [w makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [self.titleField becomeFirstResponder];
    });
}

- (void)cancel:(id)sender {
    (void)sender;
    [self.window orderOut:nil];
}

- (void)deleteItem:(id)sender {
    (void)sender;
    if (self.editingItemId.length == 0) {
        return;
    }
    [self.store removeItemWithId:self.editingItemId];
    [self.window orderOut:nil];
}

- (void)save:(id)sender {
    (void)sender;
    MLCountdownStore *store = self.store;
    if (!store) {
        return;
    }

    NSString *title =
        [self.titleField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (title.length == 0) {
        self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.error_empty_name"];
        self.hintLabel.textColor = [NSColor systemRedColor];
        return;
    }

    NSDate *due = self.duePicker.dateValue;
    BOOL snapped = [self snapWeekdaysIfNeeded:&due];
    if (snapped) {
        self.duePicker.dateValue = due;
    }

    BOOL showBar = self.showInMenuBarCheckbox.state == NSControlStateValueOn;
    MLCountdownRepeatRule rule = [self repeatRuleFromPopup];

    BOOL ok = NO;
    if (self.editingItemId.length > 0) {
        MLCountdownItem *existing = [store itemWithId:self.editingItemId];
        if (!existing) {
            self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.error_missing"];
            self.hintLabel.textColor = [NSColor systemRedColor];
            return;
        }
        MLCountdownItem *updated = [existing copy];
        updated.title = title;
        updated.dueAt = due;
        updated.repeatRule = rule;
        updated.showInMenuBar = showBar;
        updated.timeZone = [NSTimeZone localTimeZone].name;
        ok = [store updateItem:updated];
    } else {
        if (store.items.count >= MLCountdownMaxItems) {
            self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.error_max_items"];
            self.hintLabel.textColor = [NSColor systemRedColor];
            return;
        }
        MLCountdownItem *item = [MLCountdownItem itemWithTitle:title dueAt:due];
        item.repeatRule = rule;
        item.showInMenuBar = showBar;
        ok = [store addItem:item];
    }

    if (!ok) {
        /* Likely menubar cap. */
        if (showBar) {
            self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.error_menubar_cap"];
        } else {
            self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.error_save"];
        }
        self.hintLabel.textColor = [NSColor systemRedColor];
        return;
    }

    /* First successful save: ask for notification permission (C5). */
    [[UNUserNotificationCenter currentNotificationCenter]
        requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                      completionHandler:^(__unused BOOL granted, __unused NSError *error){
                      }];

    if (snapped) {
        self.hintLabel.stringValue = [MLStrings t:@"countdown.editor.hint_weekdays_snap"];
        self.hintLabel.textColor = [NSColor secondaryLabelColor];
    }
    [self.window orderOut:nil];
}

@end
