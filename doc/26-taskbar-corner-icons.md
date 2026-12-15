# 26 — 任务栏右下角自定义图标

> 用可配置的多枚右下角快捷图标替换内置「显示桌面」按钮：右键添加 / 显隐 / 删除；点击可「激活 App 再发键」或「仅模拟快捷键」。

相关：任务栏基线 [10-taskbar.md](./10-taskbar.md)、右键菜单 [11-taskbar-context-menu.md](./11-taskbar-context-menu.md)、任务卡 [26-plan.md](./26-plan.md)。

## 1. 目标

| 能力 | 行为 |
|------|------|
| 添加 | 先设快捷键（功能键勾选 + 录入按键），再选动作「全局快捷键 / 打开应用」；仅打开应用时需选 `.app` |
| 显示 | 可见图标画在任务栏右下角（左→右）；每屏同一套；无 App 时画键盘符号 |
| 显隐 | 「右下角图标 ▸」勾选切换；隐藏后不占栏宽，配置仍保留 |
| 删除 | 子菜单「删除图标 ▸」 |
| 点击 `activateAndKey`（打开应用） | 启动/激活 App → 短延迟 → `CGEvent` 模拟快捷键 |
| 点击 `keyOnly`（全局快捷键） | 不打开 App，仅模拟快捷键（当前前台生效） |
| 持久化 | `taskbar_corner_icons.json`（不进 `config.json` 列表） |
| 上限 | 8 枚 |

## 2. 非目标

- 不注册全局热键监听（快捷键只用于点击模拟）
- 不恢复内置「显示桌面」按钮（桌面点击 peek 仍保留）
- 不为每枚图标建 `NSButton`（单 `MLTaskbarView` `drawRect`）

## 3. 菜单结构

```text
显示搜索图标
────────
添加右下角图标…
右下角图标 ▸
  ✓ App名  ⌘T
  ✓ App名  ⌃C
  ────────
  删除图标 ▸
    App名
────────
MeoLaunch ▸
```

## 4. 数据

`~/Library/Application Support/meoLaunch/taskbar_corner_icons.json`

```json
{
  "version": 1,
  "icons": [
    {
      "id": "uuid",
      "appPath": "/Applications/Safari.app",
      "keyCode": 17,
      "command": true,
      "option": false,
      "control": false,
      "shift": false,
      "visible": true,
      "clickMode": "activateAndKey"
    }
  ]
}
```

`clickMode`：`activateAndKey`（默认）| `keyOnly`。

## 5. 模块

| 类型 | 职责 |
|------|------|
| `MLTaskbarCornerIcon` / `MLTaskbarCornerIconStore` | 模型 + JSON / debounce / 上限 |
| `MLKeyStrokeSimulator` | `CGEvent` 发键 |
| `MLTaskbarCornerIconEditor` | 添加面板 |
| `MLTaskbarView` | trailing 绘制 / 命中 / 右键菜单 |
| `MLTaskbarController` | 灌数据、点击分支、接线 |

## 6. 验收

1. 右键添加图标 → 栏右下角出现；重启后仍在。
2. 勾选取消显示 → 图标消失且不占宽；再勾选恢复。
3. 删除后从栏与 JSON 移除。
4. `activateAndKey`：点击先激活 App 再发键。
5. `keyOnly`：点击只发键、不切换前台 App。
6. 无「显示桌面」按钮与菜单开关；peek 仍可用。
7. `./Scripts/build.sh` 与 `./Scripts/taskbar_peek_smoke.sh` 通过。
