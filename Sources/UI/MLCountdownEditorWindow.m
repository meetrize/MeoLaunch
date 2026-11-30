#import "MLCountdownEditorWindow.h"

#import "MLCountdownStore.h"
#import "MLStrings.h"

#import <UserNotifications/UserNotifications.h>
#include <float.h>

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
@property (nonatomic, strong) NSTextField *leadLabel;
@property (nonatomic, strong) NSPopUpButton *leadPopup;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSButton *saveBtn;
@property (nonatomic, strong) NSButton *cancelBtn;
@property (nonatomic, strong) NSButton *deleteBtn;
@end

@implementation MLCountdownEditorWindow

static const CGFloat kWinW = 440;
static const CGFloat kWinH = 330;
static const CGFloat kPad = 20;
static const CGFloat kLabelW = 110;

/** Preset lead times (seconds). 0 = always. */
static const NSTimeInterval kMLCountdownLeadPresets[] = {
    0,
    15 * 60,
    30 * 60,
    60 * 60,
    3 * 60 * 60,
    6 * 60 * 60,
    12 * 60 * 60,
    24 * 60 * 60,
    3 * 24 * 60 * 60,
    7 * 24 * 60 * 60,
};
static const NSUInteger kMLCountdownLeadPresetCount =
    sizeof(kMLCountdownLeadPresets) / sizeof(kMLCountdownLeadPresets[0]);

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
                                                      target:self
                                                      action:@selector(showInMenuBarChanged:)];
    self.showInMenuBarCheckbox.frame = NSMakeRect(fieldX, y, fieldW, 24);
    [form addSubview:self.showInMenuBarCheckbox];
    y += 32;

    self.leadLabel = [self makeLabel];
    self.leadLabel.frame = NSMakeRect(kPad, y + 2, kLabelW, 20);
    [form addSubview:self.leadLabel];
    self.leadPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW, 26)
                                                pullsDown:NO];
    [form addSubview:self.leadPopup];
    y += 36;

    self.hintLabel = [self makeLabel];
    self.hintLabel.textColor = [NSColor secondaryLabelColor];
    self.hintLabel.font = [NSFont systemFontOfSize:11];
    self.hintLabel.frame = NSMakeRect(kPad, y, kWinW - 2 * kPad, 36);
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
    self.leadLabel.stringValue = [MLStrings t:@"countdown.editor.menubar_lead"];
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

    NSInteger leadSelected = self.leadPopup.indexOfSelectedItem;
    NSTimeInterval keepLead = (leadSelected >= 0 && (NSUInteger)leadSelected < kMLCountdownLeadPresetCount)
                                  ? kMLCountdownLeadPresets[leadSelected]
                                  : 0;
    [self rebuildLeadPopupSelectingSeconds:keepLead];
    [self updateLeadControlsEnabled];
}

- (NSArray<NSString *> *)leadPresetTitles {
    return @[
        [MLStrings t:@"countdown.lead.always"],
        [MLStrings t:@"countdown.lead.15m"],
        [MLStrings t:@"countdown.lead.30m"],
        [MLStrings t:@"countdown.lead.1h"],
        [MLStrings t:@"countdown.lead.3h"],
        [MLStrings t:@"countdown.lead.6h"],
        [MLStrings t:@"countdown.lead.12h"],
        [MLStrings t:@"countdown.lead.1d"],
        [MLStrings t:@"countdown.lead.3d"],
        [MLStrings t:@"countdown.lead.7d"],
    ];
}

- (void)rebuildLeadPopupSelectingSeconds:(NSTimeInterval)seconds {
    [self.leadPopup removeAllItems];
    NSArray<NSString *> *titles = [self leadPresetTitles];
    for (NSString *t in titles) {
        [self.leadPopup addItemWithTitle:t];
    }
    [self selectLeadPopupForSeconds:seconds];
}

- (void)selectLeadPopupForSeconds:(NSTimeInterval)seconds {
    NSUInteger best = 0;
    NSTimeInterval bestDiff = (NSTimeInterval)DBL_MAX;
    for (NSUInteger i = 0; i < kMLCountdownLeadPresetCount; i++) {
        NSTimeInterval diff = fabs(kMLCountdownLeadPresets[i] - seconds);
        if (diff < bestDiff) {
            bestDiff = diff;
            best = i;
        }
    }
    [self.leadPopup selectItemAtIndex:(NSInteger)best];
}

- (NSTimeInterval)leadSecondsFromPopup {
    NSInteger idx = self.leadPopup.indexOfSelectedItem;
    if (idx < 0 || (NSUInteger)idx >= kMLCountdownLeadPresetCount) {
        return 0;
    }
    return kMLCountdownLeadPresets[idx];
}

- (void)showInMenuBarChanged:(id)sender {
    (void)sender;
    [self updateLeadControlsEnabled];
}

- (void)updateLeadControlsEnabled {
    BOOL on = self.showInMenuBarCheckbox.state == NSControlStateValueOn;
    self.leadLabel.textColor = on ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    self.leadPopup.enabled = on;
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
    [self selectLeadPopupForSeconds:0];
    [self updateLeadControlsEnabled];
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
    [self selectLeadPopupForSeconds:item.menuBarLeadSeconds];
    [self updateLeadControlsEnabled];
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
    NSTimeInterval lead = showBar ? [self leadSecondsFromPopup] : 0;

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
        updated.menuBarLeadSeconds = lead;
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
        item.menuBarLeadSeconds = lead;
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
