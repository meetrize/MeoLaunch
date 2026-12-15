#import "MLTaskbarCornerIconEditor.h"

#import "MLHotKeyDisplay.h"
#import "MLStrings.h"
#import "MLTaskbarCornerIconStore.h"

#import <Carbon/Carbon.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MLTaskbarCornerIconEditorFormView : NSView
@end
@implementation MLTaskbarCornerIconEditorFormView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface MLTaskbarCornerIconEditor ()
@property (nonatomic, weak) MLTaskbarCornerIconStore *store;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy, nullable) NSString *selectedAppPath;
@property (nonatomic, assign) NSInteger keyCode;
@property (nonatomic, assign) BOOL modCommand;
@property (nonatomic, assign) BOOL modOption;
@property (nonatomic, assign) BOOL modControl;
@property (nonatomic, assign) BOOL modShift;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, strong) id localMonitor;

@property (nonatomic, strong) NSTextField *shortcutLabel;
@property (nonatomic, strong) NSButton *modCommandBtn;
@property (nonatomic, strong) NSButton *modOptionBtn;
@property (nonatomic, strong) NSButton *modControlBtn;
@property (nonatomic, strong) NSButton *modShiftBtn;
@property (nonatomic, strong) NSButton *recordBtn;
@property (nonatomic, strong) NSTextField *previewField;

@property (nonatomic, strong) NSTextField *modeLabel;
@property (nonatomic, strong) NSButton *modeKeyOnlyRadio;
@property (nonatomic, strong) NSButton *modeOpenAppRadio;

@property (nonatomic, strong) NSView *appRow;
@property (nonatomic, strong) NSTextField *appLabel;
@property (nonatomic, strong) NSTextField *appNameField;
@property (nonatomic, strong) NSButton *chooseAppBtn;

@property (nonatomic, strong) NSButton *saveBtn;
@property (nonatomic, strong) NSButton *cancelBtn;
@end

@implementation MLTaskbarCornerIconEditor

static const CGFloat kWinW = 460;
static const CGFloat kWinH = 260;
static const CGFloat kPad = 20;
static const CGFloat kLabelW = 72;

- (instancetype)initWithStore:(MLTaskbarCornerIconStore *)store {
    self = [super init];
    if (self) {
        _store = store;
        _keyCode = kVK_ANSI_T;
        _modCommand = YES;
        _modOption = NO;
        _modControl = NO;
        _modShift = NO;
    }
    return self;
}

- (void)dealloc {
    [self stopRecording];
}

- (NSTextField *)makeLabel {
    NSTextField *tf = [[NSTextField alloc] initWithFrame:NSZeroRect];
    tf.bezeled = NO;
    tf.drawsBackground = NO;
    tf.editable = NO;
    tf.selectable = NO;
    tf.font = [NSFont systemFontOfSize:13.0];
    return tf;
}

- (NSButton *)makeModifierButton:(NSString *)title {
    NSButton *b = [[NSButton alloc] initWithFrame:NSZeroRect];
    b.buttonType = NSButtonTypePushOnPushOff;
    b.bezelStyle = NSBezelStyleRounded;
    b.title = title;
    b.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    b.target = self;
    b.action = @selector(modifierToggled:);
    return b;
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
    w.level = NSFloatingWindowLevel;
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    MLTaskbarCornerIconEditorFormView *form =
        [[MLTaskbarCornerIconEditorFormView alloc] initWithFrame:NSMakeRect(0, 0, kWinW, kWinH)];
    form.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    w.contentView = form;

    CGFloat y = kPad;
    CGFloat fieldX = kPad + kLabelW + 8;
    CGFloat fieldW = kWinW - fieldX - kPad;

    /* 1) Shortcut: modifiers + record */
    self.shortcutLabel = [self makeLabel];
    self.shortcutLabel.frame = NSMakeRect(kPad, y + 4, kLabelW, 20);
    [form addSubview:self.shortcutLabel];

    CGFloat mx = fieldX;
    CGFloat mw = 36;
    CGFloat mg = 6;
    self.modCommandBtn = [self makeModifierButton:@"⌘"];
    self.modCommandBtn.frame = NSMakeRect(mx, y, mw, 26);
    [form addSubview:self.modCommandBtn];
    mx += mw + mg;
    self.modShiftBtn = [self makeModifierButton:@"⇧"];
    self.modShiftBtn.frame = NSMakeRect(mx, y, mw, 26);
    [form addSubview:self.modShiftBtn];
    mx += mw + mg;
    self.modOptionBtn = [self makeModifierButton:@"⌥"];
    self.modOptionBtn.frame = NSMakeRect(mx, y, mw, 26);
    [form addSubview:self.modOptionBtn];
    mx += mw + mg;
    self.modControlBtn = [self makeModifierButton:@"⌃"];
    self.modControlBtn.frame = NSMakeRect(mx, y, mw, 26);
    [form addSubview:self.modControlBtn];
    mx += mw + mg + 8;

    self.recordBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(toggleRecord:)];
    self.recordBtn.bezelStyle = NSBezelStyleRounded;
    self.recordBtn.frame = NSMakeRect(mx, y, fieldX + fieldW - mx, 26);
    [form addSubview:self.recordBtn];
    y += 34;

    self.previewField = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW, 22)];
    self.previewField.editable = NO;
    self.previewField.selectable = NO;
    self.previewField.bezeled = YES;
    self.previewField.bezelStyle = NSTextFieldRoundedBezel;
    self.previewField.alignment = NSTextAlignmentCenter;
    self.previewField.font = [NSFont monospacedSystemFontOfSize:13.0 weight:NSFontWeightMedium];
    [form addSubview:self.previewField];
    y += 36;

    /* 2) Mode: keyOnly vs open app */
    self.modeLabel = [self makeLabel];
    self.modeLabel.frame = NSMakeRect(kPad, y + 4, kLabelW, 20);
    [form addSubview:self.modeLabel];

    self.modeKeyOnlyRadio = [[NSButton alloc] initWithFrame:NSMakeRect(fieldX, y, fieldW * 0.48, 24)];
    self.modeKeyOnlyRadio.buttonType = NSButtonTypeRadio;
    self.modeKeyOnlyRadio.target = self;
    self.modeKeyOnlyRadio.action = @selector(modeChanged:);
    [form addSubview:self.modeKeyOnlyRadio];

    self.modeOpenAppRadio =
        [[NSButton alloc] initWithFrame:NSMakeRect(fieldX + fieldW * 0.48, y, fieldW * 0.52, 24)];
    self.modeOpenAppRadio.buttonType = NSButtonTypeRadio;
    self.modeOpenAppRadio.target = self;
    self.modeOpenAppRadio.action = @selector(modeChanged:);
    [form addSubview:self.modeOpenAppRadio];
    y += 36;

    /* 3) App row (only for open-app mode) */
    self.appRow = [[NSView alloc] initWithFrame:NSMakeRect(0, y, kWinW, 28)];
    [form addSubview:self.appRow];

    self.appLabel = [self makeLabel];
    self.appLabel.frame = NSMakeRect(kPad, 4, kLabelW, 20);
    [self.appRow addSubview:self.appLabel];
    self.appNameField =
        [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, 2, fieldW - 100, 24)];
    self.appNameField.editable = NO;
    self.appNameField.selectable = NO;
    [self.appRow addSubview:self.appNameField];
    self.chooseAppBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(chooseApp:)];
    self.chooseAppBtn.bezelStyle = NSBezelStyleRounded;
    self.chooseAppBtn.frame = NSMakeRect(fieldX + fieldW - 96, 2, 96, 24);
    [self.appRow addSubview:self.chooseAppBtn];
    y += 44;

    self.cancelBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(cancel:)];
    self.cancelBtn.bezelStyle = NSBezelStyleRounded;
    self.cancelBtn.frame = NSMakeRect(kWinW - kPad - 176, y, 80, 28);
    [form addSubview:self.cancelBtn];
    self.saveBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(save:)];
    self.saveBtn.bezelStyle = NSBezelStyleRounded;
    self.saveBtn.keyEquivalent = @"\r";
    self.saveBtn.frame = NSMakeRect(kWinW - kPad - 88, y, 88, 28);
    [form addSubview:self.saveBtn];

    self.window = w;
    [self localize];
}

- (void)localize {
    self.window.title = [MLStrings t:@"taskbar.corner_icon.editor.title"];
    self.shortcutLabel.stringValue = [MLStrings t:@"taskbar.corner_icon.editor.shortcut"];
    self.modeLabel.stringValue = [MLStrings t:@"taskbar.corner_icon.editor.mode"];
    self.modeKeyOnlyRadio.title = [MLStrings t:@"taskbar.corner_icon.editor.mode_key_only"];
    self.modeOpenAppRadio.title = [MLStrings t:@"taskbar.corner_icon.editor.mode_open_app"];
    self.appLabel.stringValue = [MLStrings t:@"taskbar.corner_icon.editor.app"];
    self.chooseAppBtn.title = [MLStrings t:@"taskbar.corner_icon.editor.choose_app"];
    self.saveBtn.title = [MLStrings t:@"taskbar.corner_icon.editor.save"];
    self.cancelBtn.title = [MLStrings t:@"taskbar.corner_icon.editor.cancel"];
    self.appNameField.placeholderString = [MLStrings t:@"taskbar.corner_icon.editor.choose_app"];
    [self refreshShortcutUI];
}

- (BOOL)isOpenAppMode {
    return self.modeOpenAppRadio.state == NSControlStateValueOn;
}

- (void)refreshShortcutUI {
    self.modCommandBtn.state = self.modCommand ? NSControlStateValueOn : NSControlStateValueOff;
    self.modShiftBtn.state = self.modShift ? NSControlStateValueOn : NSControlStateValueOff;
    self.modOptionBtn.state = self.modOption ? NSControlStateValueOn : NSControlStateValueOff;
    self.modControlBtn.state = self.modControl ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *preview = [MLHotKeyDisplay displayStringForKeyCode:self.keyCode
                                                         command:self.modCommand
                                                          option:self.modOption
                                                         control:self.modControl
                                                           shift:self.modShift];
    self.previewField.stringValue = preview ?: @"";
    if (self.recording) {
        self.recordBtn.title = [MLStrings t:@"taskbar.corner_icon.editor.recording"];
    } else {
        self.recordBtn.title = [MLStrings t:@"taskbar.corner_icon.editor.record"];
    }
}

- (void)refreshModeUI {
    BOOL openApp = [self isOpenAppMode];
    self.appRow.hidden = !openApp;
}

- (void)showAddPanel {
    [self ensureWindow];
    [self stopRecording];
    [self localize];
    self.selectedAppPath = nil;
    self.appNameField.stringValue = @"";
    self.keyCode = kVK_ANSI_T;
    self.modCommand = YES;
    self.modOption = NO;
    self.modControl = NO;
    self.modShift = NO;
    self.modeKeyOnlyRadio.state = NSControlStateValueOn;
    self.modeOpenAppRadio.state = NSControlStateValueOff;
    [self refreshShortcutUI];
    [self refreshModeUI];
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)modifierToggled:(NSButton *)sender {
    self.modCommand = (self.modCommandBtn.state == NSControlStateValueOn);
    self.modShift = (self.modShiftBtn.state == NSControlStateValueOn);
    self.modOption = (self.modOptionBtn.state == NSControlStateValueOn);
    self.modControl = (self.modControlBtn.state == NSControlStateValueOn);
    (void)sender;
    [self refreshShortcutUI];
}

- (void)modeChanged:(id)sender {
    (void)sender;
    if (sender == self.modeKeyOnlyRadio) {
        self.modeOpenAppRadio.state = NSControlStateValueOff;
        self.modeKeyOnlyRadio.state = NSControlStateValueOn;
    } else {
        self.modeKeyOnlyRadio.state = NSControlStateValueOff;
        self.modeOpenAppRadio.state = NSControlStateValueOn;
    }
    [self refreshModeUI];
}

- (BOOL)isModifierOnlyKeyCode:(unsigned short)keyCode {
    switch (keyCode) {
        case kVK_Shift:
        case kVK_RightShift:
        case kVK_Control:
        case kVK_RightControl:
        case kVK_Option:
        case kVK_RightOption:
        case kVK_Command:
        case kVK_RightCommand:
        case kVK_CapsLock:
        case kVK_Function:
            return YES;
        default:
            return NO;
    }
}

- (void)stopRecording {
    self.recording = NO;
    if (self.localMonitor) {
        [NSEvent removeMonitor:self.localMonitor];
        self.localMonitor = nil;
    }
}

- (void)toggleRecord:(id)sender {
    (void)sender;
    if (self.recording) {
        [self stopRecording];
        [self refreshShortcutUI];
        return;
    }
    [self stopRecording];
    self.recording = YES;
    [self refreshShortcutUI];
    [self.window makeKeyAndOrderFront:nil];
    __weak typeof(self) weakSelf = self;
    self.localMonitor =
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                              handler:^NSEvent *(NSEvent *event) {
                                                  __strong typeof(weakSelf) self = weakSelf;
                                                  if (!self || !self.recording) {
                                                      return event;
                                                  }
                                                  unsigned short keyCode = event.keyCode;
                                                  if (keyCode == kVK_Escape) {
                                                      [self stopRecording];
                                                      [self refreshShortcutUI];
                                                      return nil;
                                                  }
                                                  if ([self isModifierOnlyKeyCode:keyCode]) {
                                                      return nil;
                                                  }
                                                  /* Keep checkbox modifiers; only capture the key.
                                                   * If user holds modifiers while recording, sync them. */
                                                  NSEventModifierFlags flags =
                                                      event.modifierFlags &
                                                      NSEventModifierFlagDeviceIndependentFlagsMask;
                                                  BOOL heldCmd = (flags & NSEventModifierFlagCommand) != 0;
                                                  BOOL heldOpt = (flags & NSEventModifierFlagOption) != 0;
                                                  BOOL heldCtrl = (flags & NSEventModifierFlagControl) != 0;
                                                  BOOL heldShift = (flags & NSEventModifierFlagShift) != 0;
                                                  if (heldCmd || heldOpt || heldCtrl || heldShift) {
                                                      self.modCommand = heldCmd;
                                                      self.modOption = heldOpt;
                                                      self.modControl = heldCtrl;
                                                      self.modShift = heldShift;
                                                  }
                                                  self.keyCode = keyCode;
                                                  [self stopRecording];
                                                  [self refreshShortcutUI];
                                                  return nil;
                                              }];
}

- (void)chooseApp:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    if (@available(macOS 11.0, *)) {
        panel.allowedContentTypes = @[ UTTypeApplication ];
    }
    panel.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
    panel.message = [MLStrings t:@"taskbar.corner_icon.editor.choose_app"];
    __weak typeof(self) weakSelf = self;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse result) {
                      __strong typeof(weakSelf) self = weakSelf;
                      if (!self || result != NSModalResponseOK) {
                          return;
                      }
                      NSURL *url = panel.URLs.firstObject;
                      if (!url) {
                          return;
                      }
                      self.selectedAppPath = url.path.stringByStandardizingPath;
                      MLTaskbarCornerIcon *tmp =
                          [MLTaskbarCornerIcon iconWithAppPath:self.selectedAppPath
                                                       keyCode:0
                                                       command:NO
                                                        option:NO
                                                       control:NO
                                                         shift:NO
                                                     clickMode:MLTaskbarCornerIconClickActivateAndKey];
                      self.appNameField.stringValue = [tmp displayName];
                  }];
}

- (void)cancel:(id)sender {
    (void)sender;
    [self stopRecording];
    [self.window orderOut:nil];
}

- (void)save:(id)sender {
    (void)sender;
    [self stopRecording];
    MLTaskbarCornerIconStore *store = self.store;
    if (!store) {
        return;
    }
    if (store.icons.count >= MLTaskbarCornerIconMaxCount) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [MLStrings t:@"taskbar.corner_icon.editor.full"];
        [alert addButtonWithTitle:[MLStrings t:@"taskbar.audio.ok"]];
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    BOOL openApp = [self isOpenAppMode];
    if (openApp && self.selectedAppPath.length == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [MLStrings t:@"taskbar.corner_icon.editor.need_app"];
        [alert addButtonWithTitle:[MLStrings t:@"taskbar.audio.ok"]];
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    if (!self.modCommand && !self.modOption && !self.modControl && !self.modShift) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [MLStrings t:@"taskbar.corner_icon.editor.need_modifier"];
        [alert addButtonWithTitle:[MLStrings t:@"taskbar.audio.ok"]];
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    MLTaskbarCornerIconClickMode mode =
        openApp ? MLTaskbarCornerIconClickActivateAndKey : MLTaskbarCornerIconClickKeyOnly;
    NSString *path = openApp ? (self.selectedAppPath ?: @"") : @"";
    MLTaskbarCornerIcon *icon =
        [MLTaskbarCornerIcon iconWithAppPath:path
                                     keyCode:self.keyCode
                                     command:self.modCommand
                                      option:self.modOption
                                     control:self.modControl
                                       shift:self.modShift
                                   clickMode:mode];
    if (![store addIcon:icon]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [MLStrings t:@"taskbar.corner_icon.editor.full"];
        [alert addButtonWithTitle:[MLStrings t:@"taskbar.audio.ok"]];
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    [self.window orderOut:nil];
}

@end
