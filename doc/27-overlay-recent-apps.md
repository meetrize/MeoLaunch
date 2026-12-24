# 27 — Overlay「最近打开」

## 目标

在 Launchpad Overlay 搜索框与主网格之间增加独立「最近」横条；**不改变** `layout.json` 固定槽位。

## 行为

| 项 | 规格 |
|----|------|
| 位置 | 搜索框下方、主网格上方 |
| 数据 | 仅从 Overlay 启动写入；`~/Library/Application Support/meoLaunch/recent_apps.json` |
| 数量 | 按 Overlay 屏宽自动铺满一行（上限 40）；图标均匀分布 |
| 隐藏 | 搜索中 / 文件夹内 / 关闭开关 / 列表为空 |
| 交互 | 单击启动；右键复用 Overlay 菜单；不参与拖拽排版 |
| 设置 | Overlay 页：显示开关、数量、清除 |

## 配置

见 `doc/06-config-schema.md`：`ui.recent_apps_enabled` / `ui.recent_apps_max`。
