# 06 — 配置 Schema

## 1. 路径

```
~/Library/Application Support/meoLaunch/config.json
```

若目录不存在则创建，并写入默认配置。

可选并行：

```
~/Library/Preferences/com.meetrice.meolaunch.plist
```

**MVP 只用 JSON 一处**，降低复杂度。

## 2. 默认配置

```json
{
  "version": 1,
  "grid": {
    "cols": 7,
    "rows": 5,
    "padding": 48,
    "spacing": 28,
    "icon_size": 0,
    "show_labels": true
  },
  "hot_corner": {
    "enabled": true,
    "corner": "top_left",
    "size_pt": 4,
    "delay_ms": 0,
    "action": "show"
  },
  "hotkey": {
    "enabled": true,
    "key_code": 49,
    "modifiers": ["option"]
  },
  "hotkey_chip_locator": {
    "enabled": true,
    "key_code": 49,
    "modifiers": ["control", "command"]
  },
  "hotkey_cycle_windows": {
    "enabled": true,
    "key_code": 22,
    "modifiers": ["command", "shift", "option"]
  },
  "search": {
    "autofocus": true,
    "pinyin": false
  },
  "paging": {
    "wheel_threshold": 8,
    "animate": true
  },
  "scan": {
    "roots": [
      "/Applications",
      "/System/Applications",
      "~/Applications"
    ],
    "include_hidden": false,
    "refresh_seconds": 60
  },
  "ui": {
    "blur": true,
    "fade_ms": 100,
    "menubar_icon": true,
    "lsuielement": true,
    "overlay_icon_cache_max": 128,
    "recent_apps_enabled": true,
    "recent_apps_max": 7
  },
  "taskbar": {
    "enabled": true,
    "hide_system_dock": false,
    "audio_indicator": true,
    "ai_activity_indicator": true,
    "chip_locator_button": true,
    "chip_locator_hot_corner": false,
    "chip_locator_hot_corner_position": "bottom_left",
    "window_poll_seconds": 1.0
  },
  "menubar": {
    "memory_free": {
      "enabled": false,
      "interval_seconds": 2.0
    }
  },
  "launch_at_login": false
}
```

## 3. 字段说明

| 字段 | 类型 | 说明 |
|------|------|------|
| `version` | int | schema 版本，便于迁移 |
| `grid.cols` / `rows` | int | 网格；默认 7×5 |
| `grid.icon_size` | number | `0` = 按窗口自适应 |
| `hot_corner.corner` | string | `top_left` / `top_right` / `bottom_left` / `bottom_right` / `off` |
| `hot_corner.size_pt` | number | 热区正方形边长 |
| `hot_corner.delay_ms` | int | 停留多久才触发 |
| `hot_corner.action` | string | `show` \| `toggle` |
| `hotkey.key_code` | int | Carbon/虚拟键码；49 ≈ Space |
| `hotkey.modifiers` | string[] | `command` `option` `control` `shift` |
| `hotkey_chip_locator.*` | — | 快速定位芯片快捷键（默认 ⌃⌘Space）；字段同 `hotkey` |
| `hotkey_cycle_windows.*` | — | 本屏循环切换已打开窗口（默认 ⌘⇧⌥6）；字段同 `hotkey`；不含钉住未开 / 隐藏芯片 |
| `paging.wheel_threshold` | number | 滚轮累积阈值 |
| `scan.roots` | string[] | `~` 展开为 home |
| `ui.lsuielement` | bool | 不进 Dock（改后需重启生效） |
| `ui.overlay_icon_cache_max` | int | Overlay 图标 LRU 上限（32–256，默认 128） |
| `ui.recent_apps_enabled` | bool | Overlay 搜索框下「最近打开」条（默认 true）；关则不展示且不记录 |
| `ui.recent_apps_max` | int | 兼容保留；实际数量按屏宽自动铺满一行（上限 40）；数据在 `recent_apps.json` |
| `taskbar.enabled` | bool | 是否显示任务栏（默认 true） |
| `taskbar.hide_system_dock` | bool | 隐藏系统程序坞并抑制边缘唤出（默认 false；⌥⌘D 仍可临时显示） |
| `taskbar.audio_indicator` | bool | 任务芯片声音指示（默认 true） |
| `taskbar.ai_activity_indicator` | bool | Zed / Cursor 芯片 AI 对话/处理转圈指示（默认 true，见 [23-zed-ai-activity.md](./23-zed-ai-activity.md)、[24-cursor-ai-activity.md](./24-cursor-ai-activity.md)） |
| `taskbar.chip_locator_button` | bool | 任务栏最左侧「快速定位」搜索按钮（默认 true） |
| `taskbar.chip_locator_hot_corner` | bool | 鼠标移到屏幕角落打开/关闭快速定位（默认 false；需辅助功能） |
| `taskbar.chip_locator_hot_corner_position` | string | 快速定位热区角落：`top_left` / `top_right` / `bottom_left` / `bottom_right`（默认 `bottom_left`） |
| `taskbar.window_poll_seconds` | number | 窗口轮询间隔秒（0.5–5.0，默认 1.0） |
| `menubar.memory_free.enabled` | bool | 菜单栏显示整机**剩余**内存 %（默认 false） |
| `menubar.memory_free.interval_seconds` | number | 采样间隔秒（1.0–5.0，默认 2.0） |

## 4. 读写策略

- 启动：读盘 → 校验 → 缺字段补默认 → 若曾损坏则备份为 `config.json.bak` 并重建
- 设置 UI：防抖 300ms 写盘
- 不在主线程做大文件 IO（配置很小，可主线程；保持简单）

## 5. 迁移

```
version < 当前 → 按字段映射升级 → 写回新 version
```

未知字段保留（前向兼容）或丢弃（MVP 可丢弃）。
