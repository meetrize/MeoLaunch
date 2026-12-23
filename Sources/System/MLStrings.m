#import "MLStrings.h"

NSNotificationName const MLLanguageDidChangeNotification = @"MLLanguageDidChangeNotification";

@implementation MLStrings

static MLLanguage sLanguage = MLLanguageEnglish;
static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *sTable;

+ (void)initialize {
    if (self != [MLStrings class]) {
        return;
    }
    sLanguage = [self systemPreferredLanguage];
    sTable = @{
        @"menu.show_overlay" : @{
            @"en" : @"Toggle Overlay",
            @"zh" : @"切换启动器",
        },
        @"menu.retry_hot_corner" : @{
            @"en" : @"Retry Hot Corner Permission",
            @"zh" : @"重试触发角权限",
        },
        @"menu.preferences" : @{
            @"en" : @"Preferences…",
            @"zh" : @"设置…",
        },
        @"menu.quit" : @{
            @"en" : @"Quit MeoLaunch",
            @"zh" : @"退出 MeoLaunch",
        },
        @"menu.add_countdown" : @{
            @"en" : @"Add Countdown…",
            @"zh" : @"添加倒计时…",
        },
        @"countdown.editor.title_new" : @{
            @"en" : @"Add Countdown",
            @"zh" : @"添加倒计时",
        },
        @"countdown.editor.title_edit" : @{
            @"en" : @"Edit Countdown",
            @"zh" : @"编辑倒计时",
        },
        @"countdown.editor.name" : @{
            @"en" : @"Name",
            @"zh" : @"事件名称",
        },
        @"countdown.editor.name_placeholder" : @{
            @"en" : @"e.g. Holiday",
            @"zh" : @"例如：假期",
        },
        @"countdown.editor.due" : @{
            @"en" : @"Due",
            @"zh" : @"到期时间",
        },
        @"countdown.editor.repeat" : @{
            @"en" : @"Repeat",
            @"zh" : @"循环",
        },
        @"countdown.editor.show_in_menubar" : @{
            @"en" : @"Show in menu bar",
            @"zh" : @"显示在菜单栏",
        },
        @"countdown.editor.menubar_lead" : @{
            @"en" : @"Show ahead",
            @"zh" : @"提前显示",
        },
        @"countdown.lead.always" : @{
            @"en" : @"Always",
            @"zh" : @"始终显示",
        },
        @"countdown.lead.15m" : @{
            @"en" : @"15 minutes before",
            @"zh" : @"提前 15 分钟",
        },
        @"countdown.lead.30m" : @{
            @"en" : @"30 minutes before",
            @"zh" : @"提前 30 分钟",
        },
        @"countdown.lead.1h" : @{
            @"en" : @"1 hour before",
            @"zh" : @"提前 1 小时",
        },
        @"countdown.lead.3h" : @{
            @"en" : @"3 hours before",
            @"zh" : @"提前 3 小时",
        },
        @"countdown.lead.6h" : @{
            @"en" : @"6 hours before",
            @"zh" : @"提前 6 小时",
        },
        @"countdown.lead.12h" : @{
            @"en" : @"12 hours before",
            @"zh" : @"提前 12 小时",
        },
        @"countdown.lead.1d" : @{
            @"en" : @"1 day before",
            @"zh" : @"提前 1 天",
        },
        @"countdown.lead.3d" : @{
            @"en" : @"3 days before",
            @"zh" : @"提前 3 天",
        },
        @"countdown.lead.7d" : @{
            @"en" : @"7 days before",
            @"zh" : @"提前 7 天",
        },
        @"countdown.editor.save" : @{
            @"en" : @"Save",
            @"zh" : @"保存",
        },
        @"countdown.editor.cancel" : @{
            @"en" : @"Cancel",
            @"zh" : @"取消",
        },
        @"countdown.editor.delete" : @{
            @"en" : @"Delete",
            @"zh" : @"删除",
        },
        @"countdown.editor.error_empty_name" : @{
            @"en" : @"Please enter a name.",
            @"zh" : @"请填写事件名称。",
        },
        @"countdown.editor.error_missing" : @{
            @"en" : @"This countdown no longer exists.",
            @"zh" : @"该倒计时已不存在。",
        },
        @"countdown.editor.error_max_items" : @{
            @"en" : @"Limit reached (20 countdowns).",
            @"zh" : @"已达上限（最多 20 条）。",
        },
        @"countdown.editor.error_menubar_cap" : @{
            @"en" : @"Menu bar limit is 5. Turn off “Show in menu bar” or hide another.",
            @"zh" : @"菜单栏最多显示 5 条。请取消勾选或先隐藏其他项。",
        },
        @"countdown.editor.error_save" : @{
            @"en" : @"Could not save.",
            @"zh" : @"保存失败。",
        },
        @"countdown.editor.hint_weekdays_snap" : @{
            @"en" : @"Weekday repeat: weekend date moved to next Monday.",
            @"zh" : @"工作日循环：周末已调整到下周一。",
        },
        @"countdown.repeat.none" : @{
            @"en" : @"Off",
            @"zh" : @"关闭",
        },
        @"countdown.repeat.daily" : @{
            @"en" : @"Daily",
            @"zh" : @"每天",
        },
        @"countdown.repeat.weekly" : @{
            @"en" : @"Weekly",
            @"zh" : @"每周",
        },
        @"countdown.repeat.monthly" : @{
            @"en" : @"Monthly",
            @"zh" : @"每月",
        },
        @"countdown.repeat.yearly" : @{
            @"en" : @"Yearly",
            @"zh" : @"每年",
        },
        @"countdown.repeat.weekdays" : @{
            @"en" : @"Weekdays",
            @"zh" : @"工作日",
        },
        @"countdown.menu.section" : @{
            @"en" : @"Countdowns",
            @"zh" : @"倒计时",
        },
        @"countdown.menu.edit" : @{
            @"en" : @"Edit…",
            @"zh" : @"编辑…",
        },
        @"countdown.menu.show_in_menubar" : @{
            @"en" : @"Show in Menu Bar",
            @"zh" : @"显示在菜单栏",
        },
        @"countdown.menu.hide_from_menubar" : @{
            @"en" : @"Hide from Menu Bar",
            @"zh" : @"从菜单栏隐藏",
        },
        @"countdown.menu.delete" : @{
            @"en" : @"Delete",
            @"zh" : @"删除",
        },
        @"countdown.remaining.expired" : @{
            @"en" : @"Expired",
            @"zh" : @"已到期",
        },
        @"countdown.remaining.days_hm" : @{
            @"en" : @"%ldd %ld:%02ld",
            @"zh" : @"%ld天 %ld:%02ld",
        },
        @"countdown.notify.fallback_title" : @{
            @"en" : @"Countdown",
            @"zh" : @"倒计时",
        },
        @"countdown.notify.expired_body" : @{
            @"en" : @"This countdown has ended.",
            @"zh" : @"该倒计时已到期。",
        },
        @"menu.tooltip" : @{
            @"en" : @"MeoLaunch",
            @"zh" : @"MeoLaunch",
        },
        @"taskbar.pin" : @{
            @"en" : @"Pin",
            @"zh" : @"钉住",
        },
        @"taskbar.unpin" : @{
            @"en" : @"Unpin",
            @"zh" : @"取消钉住",
        },
        @"taskbar.hide_chip" : @{
            @"en" : @"Hide Task Chip",
            @"zh" : @"隐藏任务芯片",
        },
        @"taskbar.show_chip" : @{
            @"en" : @"Show Task Chip",
            @"zh" : @"显示任务芯片",
        },
        @"taskbar.show_hidden_chips" : @{
            @"en" : @"Show Hidden Chips",
            @"zh" : @"显示隐藏芯片",
        },
        @"taskbar.hidden_chips_empty" : @{
            @"en" : @"No Hidden Chips",
            @"zh" : @"暂无隐藏芯片",
        },
        @"taskbar.close" : @{
            @"en" : @"Close",
            @"zh" : @"关闭",
        },
        @"taskbar.minimize" : @{
            @"en" : @"Minimize",
            @"zh" : @"最小化",
        },
        @"taskbar.restore" : @{
            @"en" : @"Restore",
            @"zh" : @"还原",
        },
        @"taskbar.enter_fullscreen" : @{
            @"en" : @"Enter Full Screen",
            @"zh" : @"进入全屏",
        },
        @"taskbar.exit_fullscreen" : @{
            @"en" : @"Exit Full Screen",
            @"zh" : @"退出全屏",
        },
        @"taskbar.show_search_button" : @{
            @"en" : @"Show Search Icon",
            @"zh" : @"显示搜索图标",
        },
        @"taskbar.corner_icon.add" : @{
            @"en" : @"Add Corner Icon…",
            @"zh" : @"添加右下角图标…",
        },
        @"taskbar.corner_icon.submenu" : @{
            @"en" : @"Corner Icons",
            @"zh" : @"右下角图标",
        },
        @"taskbar.corner_icon.empty" : @{
            @"en" : @"No Corner Icons",
            @"zh" : @"暂无右下角图标",
        },
        @"taskbar.corner_icon.delete_submenu" : @{
            @"en" : @"Delete Icon",
            @"zh" : @"删除图标",
        },
        @"taskbar.corner_icon.editor.title" : @{
            @"en" : @"Add Corner Icon",
            @"zh" : @"添加右下角图标",
        },
        @"taskbar.corner_icon.editor.app" : @{
            @"en" : @"App",
            @"zh" : @"应用",
        },
        @"taskbar.corner_icon.editor.choose_app" : @{
            @"en" : @"Choose App…",
            @"zh" : @"选择应用…",
        },
        @"taskbar.corner_icon.editor.shortcut" : @{
            @"en" : @"Shortcut",
            @"zh" : @"快捷键",
        },
        @"taskbar.corner_icon.editor.record" : @{
            @"en" : @"Click to Record Key",
            @"zh" : @"点击录入按键",
        },
        @"taskbar.corner_icon.editor.recording" : @{
            @"en" : @"Press a Key… (Esc cancel)",
            @"zh" : @"请按下一个键…（Esc 取消）",
        },
        @"taskbar.corner_icon.editor.mode" : @{
            @"en" : @"Action",
            @"zh" : @"动作",
        },
        @"taskbar.corner_icon.editor.mode_key_only" : @{
            @"en" : @"Global Shortcut",
            @"zh" : @"全局快捷键",
        },
        @"taskbar.corner_icon.editor.mode_open_app" : @{
            @"en" : @"Open App",
            @"zh" : @"打开应用",
        },
        @"taskbar.corner_icon.editor.save" : @{
            @"en" : @"Add",
            @"zh" : @"添加",
        },
        @"taskbar.corner_icon.editor.cancel" : @{
            @"en" : @"Cancel",
            @"zh" : @"取消",
        },
        @"taskbar.corner_icon.editor.need_app" : @{
            @"en" : @"Please choose an application.",
            @"zh" : @"请选择一个应用。",
        },
        @"taskbar.corner_icon.editor.need_modifier" : @{
            @"en" : @"Please select at least one modifier (⌘⌥⌃⇧).",
            @"zh" : @"请至少选择一个功能键（⌘⌥⌃⇧）。",
        },
        @"taskbar.corner_icon.editor.full" : @{
            @"en" : @"Corner icon limit reached (8).",
            @"zh" : @"右下角图标已达上限（8）。",
        },
        @"taskbar.submenu.meolaunch" : @{
            @"en" : @"MeoLaunch",
            @"zh" : @"MeoLaunch",
        },
        @"taskbar.about" : @{
            @"en" : @"About MeoLaunch",
            @"zh" : @"关于 MeoLaunch",
        },
        @"taskbar.about.body" : @{
            @"en" : @"Version %@ (%@)",
            @"zh" : @"版本 %@（%@）",
        },
        @"taskbar.audio.mute_failed" : @{
            @"en" : @"Couldn’t mute this app",
            @"zh" : @"无法静音此应用",
        },
        @"taskbar.audio.mute_failed_detail" : @{
            @"en" : @"Grant System Audio Recording permission in System Settings, or try again.",
            @"zh" : @"请在系统设置中允许「系统音频录制」权限后重试。",
        },
        @"taskbar.audio.ok" : @{
            @"en" : @"OK",
            @"zh" : @"好",
        },
        @"taskbar.audio.mute" : @{
            @"en" : @"Mute App",
            @"zh" : @"静音此应用",
        },
        @"taskbar.audio.unmute" : @{
            @"en" : @"Unmute App",
            @"zh" : @"取消静音",
        },
        @"overlay.recent.title" : @{
            @"en" : @"Recent",
            @"zh" : @"最近",
        },
        @"overlay.menu.open" : @{
            @"en" : @"Open",
            @"zh" : @"打开",
        },
        @"prefs.recent_apps_enabled" : @{
            @"en" : @"Show recently opened apps under search",
            @"zh" : @"在搜索框下方显示最近打开的应用",
        },
        @"prefs.recent_apps_max" : @{
            @"en" : @"Recent count",
            @"zh" : @"最近数量",
        },
        @"prefs.recent_apps_clear" : @{
            @"en" : @"Clear recent",
            @"zh" : @"清除最近",
        },
        @"overlay.menu.reveal_in_finder" : @{
            @"en" : @"Show in Finder",
            @"zh" : @"在访达中显示",
        },
        @"overlay.menu.pin" : @{
            @"en" : @"Pin to Taskbar",
            @"zh" : @"固定到任务栏",
        },
        @"overlay.menu.unpin" : @{
            @"en" : @"Unpin from Taskbar",
            @"zh" : @"从任务栏取消固定",
        },
        @"overlay.menu.move_to" : @{
            @"en" : @"Move to",
            @"zh" : @"移动到",
        },
        @"overlay.menu.no_folders" : @{
            @"en" : @"No Groups",
            @"zh" : @"暂无分组",
        },
        @"overlay.menu.folder_default" : @{
            @"en" : @"Folder",
            @"zh" : @"文件夹",
        },
        @"overlay.menu.uninstall" : @{
            @"en" : @"Uninstall…",
            @"zh" : @"卸载…",
        },
        @"overlay.uninstall.title" : @{
            @"en" : @"Uninstall “%@”?",
            @"zh" : @"卸载「%@」？",
        },
        @"overlay.uninstall.body" : @{
            @"en" : @"The app will be moved to Trash and can be restored. If it is running, the move may fail.",
            @"zh" : @"将把应用移入废纸篓，可从废纸篓还原。若应用正在运行，操作可能失败。",
        },
        @"overlay.uninstall.confirm" : @{
            @"en" : @"Move to Trash",
            @"zh" : @"移入废纸篓",
        },
        @"overlay.uninstall.running_note" : @{
            @"en" : @"This app appears to be running.",
            @"zh" : @"该应用似乎正在运行。",
        },
        @"overlay.uninstall.failed" : @{
            @"en" : @"Could not move the app to Trash.",
            @"zh" : @"无法将应用移入废纸篓。",
        },
        @"overlay.uninstall.protected" : @{
            @"en" : @"This app cannot be uninstalled from MeoLaunch.",
            @"zh" : @"无法从 MeoLaunch 卸载此应用。",
        },
        @"overlay.uninstall.cancel" : @{
            @"en" : @"Cancel",
            @"zh" : @"取消",
        },
        @"overlay.uninstall.ok" : @{
            @"en" : @"OK",
            @"zh" : @"好",
        },
        @"overlay.uninstall.uninstaller_title" : @{
            @"en" : @"“%@” has an uninstaller",
            @"zh" : @"「%@」提供了专用卸载程序",
        },
        @"overlay.uninstall.uninstaller_body" : @{
            @"en" : @"Run the uninstaller first when possible, so drivers or privileged components are removed cleanly.",
            @"zh" : @"建议先运行卸载程序，以免残留驱动或特权组件。",
        },
        @"overlay.uninstall.open_uninstaller" : @{
            @"en" : @"Open Uninstaller",
            @"zh" : @"打开卸载程序",
        },
        @"overlay.uninstall.trash_anyway" : @{
            @"en" : @"Move to Trash Anyway…",
            @"zh" : @"仍移入废纸篓…",
        },
        @"overlay.uninstall.leftovers_body" : @{
            @"en" : @"Possible leftovers (%lu). Checked items will also move to Trash (restorable).",
            @"zh" : @"检测到可能残留 %lu 项。勾选的项将一并移入废纸篓（可还原）。",
        },
        @"overlay.uninstall.select_all" : @{
            @"en" : @"Select All",
            @"zh" : @"全选",
        },
        @"prefs.title" : @{
            @"en" : @"MeoLaunch Preferences",
            @"zh" : @"MeoLaunch 设置",
        },
        @"prefs.language" : @{
            @"en" : @"Language",
            @"zh" : @"语言",
        },
        @"prefs.lang.en" : @{
            @"en" : @"English",
            @"zh" : @"English",
        },
        @"prefs.lang.zh" : @{
            @"en" : @"中文",
            @"zh" : @"中文",
        },
        @"prefs.grid_cols" : @{
            @"en" : @"Columns",
            @"zh" : @"列数",
        },
        @"prefs.grid_rows" : @{
            @"en" : @"Rows",
            @"zh" : @"行数",
        },
        @"prefs.icon_size" : @{
            @"en" : @"Icon size",
            @"zh" : @"图标大小",
        },
        @"prefs.icon_auto" : @{
            @"en" : @"Auto",
            @"zh" : @"自动",
        },
        @"prefs.overlay_opacity" : @{
            @"en" : @"Opacity",
            @"zh" : @"透明度",
        },
        @"prefs.overlay_screen" : @{
            @"en" : @"Display",
            @"zh" : @"显示器",
        },
        @"prefs.overlay_screen.mouse" : @{
            @"en" : @"Follow mouse",
            @"zh" : @"跟随鼠标",
        },
        @"prefs.overlay_screen.main" : @{
            @"en" : @"Main display",
            @"zh" : @"主显示器",
        },
        @"prefs.overlay_screen.main_suffix" : @{
            @"en" : @" (Main)",
            @"zh" : @"（主屏）",
        },
        @"prefs.launch_at_login" : @{
            @"en" : @"Launch at login",
            @"zh" : @"开机启动",
        },
        @"prefs.launch_at_login_failed" : @{
            @"en" : @"Couldn’t Change Login Item",
            @"zh" : @"无法更改开机启动",
        },
        @"prefs.launch_at_login_failed_info" : @{
            @"en" : @"Open System Settings → General → Login Items and allow MeoLaunch, or move the app to /Applications and try again.",
            @"zh" : @"请在「系统设置 → 通用 → 登录项」中允许 MeoLaunch，或将应用移到「应用程序」文件夹后再试。",
        },
        @"prefs.hot_corner_enabled" : @{
            @"en" : @"Hot corner enabled",
            @"zh" : @"启用触发角",
        },
        @"prefs.hot_corner" : @{
            @"en" : @"Hot corner",
            @"zh" : @"触发角位置",
        },
        @"prefs.corner.top_left" : @{
            @"en" : @"Top Left",
            @"zh" : @"左上角",
        },
        @"prefs.corner.top_right" : @{
            @"en" : @"Top Right",
            @"zh" : @"右上角",
        },
        @"prefs.corner.bottom_left" : @{
            @"en" : @"Bottom Left",
            @"zh" : @"左下角",
        },
        @"prefs.corner.bottom_right" : @{
            @"en" : @"Bottom Right",
            @"zh" : @"右下角",
        },
        @"prefs.corner.off" : @{
            @"en" : @"Off",
            @"zh" : @"关闭",
        },
        @"prefs.hot_size" : @{
            @"en" : @"Hot size (pt)",
            @"zh" : @"热区大小 (pt)",
        },
        @"prefs.hotkey_enabled" : @{
            @"en" : @"Launcher shortcut",
            @"zh" : @"启动器快捷键",
        },
        @"prefs.hotkey_shortcut" : @{
            @"en" : @"Shortcut",
            @"zh" : @"快捷键",
        },
        @"prefs.hotkey_record_prompt" : @{
            @"en" : @"Press shortcut…",
            @"zh" : @"按下快捷键…",
        },
        @"prefs.chip_locator_hotkey_enabled" : @{
            @"en" : @"Quick locate task chips",
            @"zh" : @"快速定位任务芯片",
        },
        @"prefs.chip_locator_hotkey_shortcut" : @{
            @"en" : @"Locate shortcut",
            @"zh" : @"定位快捷键",
        },
        @"prefs.cycle_windows_hotkey_enabled" : @{
            @"en" : @"Cycle open windows on this screen",
            @"zh" : @"循环切换本屏已打开窗口",
        },
        @"prefs.cycle_windows_hotkey_shortcut" : @{
            @"en" : @"Cycle shortcut",
            @"zh" : @"切换快捷键",
        },
        @"locator.close" : @{
            @"en" : @"Close",
            @"zh" : @"关闭",
        },
        @"locator.close_item" : @{
            @"en" : @"Close window",
            @"zh" : @"关闭窗口",
        },
        @"locator.quit_item" : @{
            @"en" : @"Quit app",
            @"zh" : @"结束进程",
        },
        @"locator.subtitle_busy" : @{
            @"en" : @"In conversation",
            @"zh" : @"对话中",
        },
        @"locator.search_placeholder" : @{
            @"en" : @"Search windows or apps",
            @"zh" : @"搜索窗口或应用",
        },
        @"locator.hint_keys" : @{
            @"en" : @"↑↓ Select   ⏎ Open   Esc Close",
            @"zh" : @"↑↓ 选择    ⏎ 打开    Esc 关闭",
        },
        @"locator.section_this_display" : @{
            @"en" : @"This Display · %@",
            @"zh" : @"本显示器 · %@",
        },
        @"locator.section_display" : @{
            @"en" : @"Display · %@",
            @"zh" : @"显示器 · %@",
        },
        @"locator.section_pinned_launch" : @{
            @"en" : @"Quick Launch",
            @"zh" : @"快捷启动",
        },
        @"locator.section_hidden" : @{
            @"en" : @"Hidden",
            @"zh" : @"已隐藏",
        },
        @"locator.subtitle_running" : @{
            @"en" : @"Running",
            @"zh" : @"运行中",
        },
        @"locator.subtitle_pinned" : @{
            @"en" : @"Pinned",
            @"zh" : @"钉住",
        },
        @"locator.subtitle_launch" : @{
            @"en" : @"Click to launch",
            @"zh" : @"点击启动",
        },
        @"locator.subtitle_hidden" : @{
            @"en" : @"Hidden from taskbar",
            @"zh" : @"已从任务栏隐藏",
        },
        @"locator.show_all" : @{
            @"en" : @"Show all",
            @"zh" : @"显示全部",
        },
        @"locator.show_all_fmt" : @{
            @"en" : @"Show all (%lu more)",
            @"zh" : @"显示全部（还有 %lu 项）",
        },
        @"locator.show_less" : @{
            @"en" : @"Show less",
            @"zh" : @"显示较少",
        },
        @"locator.no_match" : @{
            @"en" : @"No matches",
            @"zh" : @"无匹配",
        },
        @"locator.empty" : @{
            @"en" : @"No task chips",
            @"zh" : @"暂无任务芯片",
        },
        @"prefs.taskbar_enabled" : @{
            @"en" : @"Show taskbar",
            @"zh" : @"显示任务栏",
        },
        @"prefs.taskbar_audio_indicator" : @{
            @"en" : @"Show sound indicator on taskbar (mute on click)",
            @"zh" : @"任务栏显示声音指示（点击可静音）",
        },
        @"prefs.taskbar_ai_activity" : @{
            @"en" : @"Show AI activity spinner on taskbar chips (Zed / Cursor)",
            @"zh" : @"任务栏芯片显示 AI 对话/处理指示（Zed / Cursor）",
        },
        @"prefs.hide_system_dock" : @{
            @"en" : @"Hide macOS Dock (no edge reveal)",
            @"zh" : @"隐藏 macOS 程序坞（底部边缘也不弹出）",
        },
        @"prefs.hide_system_dock_hint" : @{
            @"en" : @"Turns on Dock auto-hide and sets a very long edge delay so the Dock stays away while MeoLaunch’s taskbar is in use. Press ⌥⌘D to show the Dock temporarily. Turning this off restores your previous Dock settings.",
            @"zh" : @"开启程序坞自动隐藏，并将边缘唤出延迟设得极长，避免鼠标移到屏幕边缘时弹出。需要时可按 ⌥⌘D 临时显示。关闭本选项会恢复你原先的程序坞设置。",
        },
        @"prefs.chip_locator_hot_corner" : @{
            @"en" : @"Open Chip Locator from hot corner",
            @"zh" : @"鼠标移到屏幕角落打开快速定位",
        },
        @"prefs.chip_locator_hot_corner_hint" : @{
            @"en" : @"Choose which screen corner opens or closes Chip Locator (same as the search button). Requires Accessibility. Avoid the same corner as the launcher hot corner. You can hide the taskbar search button if you only want the corner.",
            @"zh" : @"选择屏幕哪个角打开/关闭快速定位面板（与搜索按钮相同）。需要辅助功能权限。尽量不要与启动台触发角相同。若只想用热区，可关掉任务栏搜索按钮。",
        },
        @"prefs.tab.general" : @{
            @"en" : @"General",
            @"zh" : @"通用",
        },
        @"prefs.tab.overlay" : @{
            @"en" : @"Launcher",
            @"zh" : @"启动台",
        },
        @"prefs.tab.hotkeys" : @{
            @"en" : @"Hotkeys",
            @"zh" : @"快捷触发",
        },
        @"prefs.tab.taskbar" : @{
            @"en" : @"Taskbar",
            @"zh" : @"任务栏",
        },
        @"prefs.tab.performance" : @{
            @"en" : @"Performance",
            @"zh" : @"性能",
        },
        @"prefs.section.hidden_chips" : @{
            @"en" : @"Hidden Task Chips",
            @"zh" : @"已隐藏的任务芯片",
        },
        @"prefs.hidden_chips_hint" : @{
            @"en" : @"Apps completely hidden from the taskbar. Select one and show it again (also via taskbar right-click).",
            @"zh" : @"已从任务栏完全隐藏的应用。选中后可重新显示（也可在任务栏右键「显示隐藏芯片」）。",
        },
        @"prefs.hidden_chips_empty" : @{
            @"en" : @"No hidden task chips",
            @"zh" : @"暂无已隐藏的任务芯片",
        },
        @"prefs.show_hidden_chip" : @{
            @"en" : @"Show Task Chip",
            @"zh" : @"显示任务芯片",
        },
        @"prefs.memory_free_enabled" : @{
            @"en" : @"Show free memory % in menu bar",
            @"zh" : @"菜单栏显示剩余内存 %",
        },
        @"menubar.memory_free.tooltip" : @{
            @"en" : @"Memory free: %d%% · %@",
            @"zh" : @"剩余内存：%d%% · %@",
        },
        @"prefs.window_poll" : @{
            @"en" : @"Window poll",
            @"zh" : @"窗口轮询",
        },
        @"prefs.overlay_icon_cache" : @{
            @"en" : @"Icon cache",
            @"zh" : @"图标缓存",
        },
        @"prefs.refresh_icon_cache" : @{
            @"en" : @"Refresh Icons",
            @"zh" : @"更新图标缓存",
        },
        @"prefs.refresh_icon_cache_hint" : @{
            @"en" : @"Clear cached icons and reload from apps (use after an app changes its icon).",
            @"zh" : @"清除已缓存图标并从应用重新加载（应用更换图标后使用）。",
        },
        @"prefs.refresh_icon_cache_done" : @{
            @"en" : @"Icons refreshed.",
            @"zh" : @"图标缓存已更新。",
        },
        @"prefs.scan_title" : @{
            @"en" : @"App Folders",
            @"zh" : @"应用目录",
        },
        @"prefs.scan_hint" : @{
            @"en" : @"Add folders with .app on external disks; scans that folder and one level of subfolders.",
            @"zh" : @"外接硬盘上的 .app 可加在这里；仅扫描该文件夹及一层子文件夹。",
        },
        @"prefs.system_dirs" : @{
            @"en" : @"System folders (read-only)",
            @"zh" : @"系统目录（只读）",
        },
        @"prefs.extra_dirs" : @{
            @"en" : @"Extra folders",
            @"zh" : @"额外目录",
        },
        @"prefs.add_folder" : @{
            @"en" : @"Add Folder…",
            @"zh" : @"添加文件夹…",
        },
        @"prefs.remove" : @{
            @"en" : @"Remove",
            @"zh" : @"移除",
        },
        @"prefs.rescan" : @{
            @"en" : @"Rescan",
            @"zh" : @"重新扫描",
        },
        @"prefs.config_path" : @{
            @"en" : @"Config: %@",
            @"zh" : @"配置：%@",
        },
        @"prefs.unmounted" : @{
            @"en" : @"%@ (unmounted)",
            @"zh" : @"%@（未挂载）",
        },
        @"prefs.add_prompt" : @{
            @"en" : @"Add",
            @"zh" : @"添加",
        },
        @"prefs.add_message" : @{
            @"en" : @"Choose a folder that contains .app items (for example Apps on an external disk).",
            @"zh" : @"选择包含 .app 的文件夹（例如外接硬盘上的 Apps）",
        },
        @"prefs.add_failed_title" : @{
            @"en" : @"Couldn’t Add Folder",
            @"zh" : @"未能添加目录",
        },
        @"prefs.add_failed_info" : @{
            @"en" : @"The path is invalid, or it’s already in the list.",
            @"zh" : @"路径无效，或已在列表中。",
        },
        @"prefs.ok" : @{
            @"en" : @"OK",
            @"zh" : @"好",
        },
        @"prefs.done" : @{
            @"en" : @"Done",
            @"zh" : @"完成",
        },
        @"prefs.reset" : @{
            @"en" : @"Restore Defaults…",
            @"zh" : @"恢复默认…",
        },
        @"prefs.reset_title" : @{
            @"en" : @"Restore Defaults?",
            @"zh" : @"恢复默认设置？",
        },
        @"prefs.reset_info" : @{
            @"en" : @"Grid, overlay, hot corner, shortcut, taskbar, and performance settings will reset. Language, login item, and extra app folders are kept.",
            @"zh" : @"将恢复网格、遮罩、触发角、快捷键、任务栏与性能相关设置。语言、开机启动与额外应用目录会保留。",
        },
        @"prefs.reset_confirm" : @{
            @"en" : @"Restore",
            @"zh" : @"恢复",
        },
        @"prefs.reset_cancel" : @{
            @"en" : @"Cancel",
            @"zh" : @"取消",
        },
        @"prefs.section.general" : @{
            @"en" : @"General",
            @"zh" : @"通用",
        },
        @"prefs.section.hot" : @{
            @"en" : @"Hot Corner & Shortcut",
            @"zh" : @"触发与快捷键",
        },
        @"prefs.section.performance" : @{
            @"en" : @"Performance",
            @"zh" : @"性能",
        },
        @"prefs.system_dirs_inline" : @{
            @"en" : @"System: %@",
            @"zh" : @"系统：%@",
        },
        @"a11y.title" : @{
            @"en" : @"Accessibility Permission Required",
            @"zh" : @"需要「辅助功能」权限",
        },
        @"a11y.body" : @{
            @"en" : @"MeoLaunch needs Accessibility for the hot corner, taskbar window actions, and corner-icon shortcuts.\n\nOpen System Settings → Privacy & Security → Accessibility, enable MeoLaunch, then return here.\n\nWithout permission you can still open the launcher from the menu bar or its keyboard shortcut.",
            @"zh" : @"MeoLaunch 的触发角、任务栏窗口操作、右下角图标快捷键都需要「辅助功能」权限。\n\n请打开「系统设置 → 隐私与安全性 → 辅助功能」，勾选 MeoLaunch 后返回。\n\n未授权时仍可通过菜单栏或启动器快捷键打开。",
        },
        @"a11y.body_corner" : @{
            @"en" : @"Corner-icon shortcuts need Accessibility so MeoLaunch can send key events to other apps.\n\nOpen System Settings → Privacy & Security → Accessibility, turn on MeoLaunch, then click the icon again.",
            @"zh" : @"右下角图标发送快捷键需要「辅助功能」权限，才能把按键发给其他应用。\n\n请打开「系统设置 → 隐私与安全性 → 辅助功能」，打开 MeoLaunch 开关，然后再次点击图标。",
        },
        @"a11y.open_settings" : @{
            @"en" : @"Open System Settings",
            @"zh" : @"打开系统设置",
        },
        @"a11y.later" : @{
            @"en" : @"Later",
            @"zh" : @"稍后",
        },
    };
}

+ (MLLanguage)systemPreferredLanguage {
    for (NSString *lang in [NSLocale preferredLanguages]) {
        if ([lang hasPrefix:@"zh"]) {
            return MLLanguageChinese;
        }
        if ([lang hasPrefix:@"en"]) {
            return MLLanguageEnglish;
        }
    }
    return MLLanguageEnglish;
}

+ (MLLanguage)languageFromCode:(NSString *)code {
    if ([code isEqualToString:@"zh"] || [code hasPrefix:@"zh-"] || [code hasPrefix:@"zh_"]) {
        return MLLanguageChinese;
    }
    return MLLanguageEnglish;
}

+ (NSString *)codeForLanguage:(MLLanguage)language {
    return language == MLLanguageChinese ? @"zh" : @"en";
}

+ (MLLanguage)language {
    return sLanguage;
}

+ (void)setLanguage:(MLLanguage)language {
    if (sLanguage == language) {
        return;
    }
    sLanguage = language;
    [[NSNotificationCenter defaultCenter] postNotificationName:MLLanguageDidChangeNotification
                                                        object:nil];
}

+ (NSString *)t:(NSString *)key {
    if (key.length == 0) {
        return @"";
    }
    NSDictionary<NSString *, NSString *> *entry = sTable[key];
    if (!entry) {
        return key;
    }
    NSString *code = [self codeForLanguage:sLanguage];
    NSString *value = entry[code];
    if (value.length) {
        return value;
    }
    value = entry[@"en"];
    return value.length ? value : key;
}

@end
