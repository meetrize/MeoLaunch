# 26-Plan — 任务栏右下角自定义图标（自动化任务卡）

> 用户说「继续」「全自动开发」「做 R 计划」「按 26-plan」「右下角图标」「Corner Icon」等 → 读下方 **Status**，执行第一个 `pending` 卡。  
> 设计：[26-taskbar-corner-icons.md](./26-taskbar-corner-icons.md)

## Status

| ID | 状态 | 备注 |
|----|------|------|
| R0 | done | Store + Item（含 clickMode）+ JSON/debounce/上限 8；build OK |
| R1 | done | MLKeyStrokeSimulator + 两种点击模式；build OK |
| R2 | done | trailing 多图标绘制/命中；移除 Show Desktop 按钮 UI；build OK |
| R3 | done | 右键添加/显隐/删除 + Editor 面板 + Strings；build OK |
| R4 | done | Controller/AppDelegate 接线；去 Show Desktop 开关；peek smoke OK |
| R5 | done | doc/26 + overview 链接 + cursor rule；build OK |

## 执行协议

1. **一次一卡**；验收后可立即下一张。  
2. 每卡结束：`./Scripts/build.sh` 必须通过（纯文档卡除外）。  
3. 禁止第三方库；不改 `doc/00`–`doc/06` 正文（overview 索引除外）。  
4. Commit 仅在用户明确要求时；message 用简体中文。  
5. 改完把 Status 标 `done` 并写备注。  
6. 遵守 peek 不变量：`.cursor/rules/taskbar-peek-invariants.mdc`。  
7. 不注册全局热键；快捷键仅点击模拟。  
8. 移除「显示桌面」按钮；保留桌面 peek。  

## 任务卡摘要

### R0 — Store
- `MLTaskbarCornerIcon` / `MLTaskbarCornerIconStore` → `taskbar_corner_icons.json`

### R1 — 发键
- `MLKeyStrokeSimulator`；`activateAndKey` / `keyOnly`

### R2 — View
- trailing 多槽；去掉 Show Desktop 绘制/命中

### R3 — 菜单 + Editor
- 添加面板（OpenPanel + HotKeyRecorder + 点击模式）；显隐/删除；Strings

### R4 — 接线
- AppDelegate / Controller；去掉 Show Desktop config 开关接线

### R5 — 文档
- 本设计 + plan + cursor rule + overview 索引
