# meoLaunch — macOS Launchpad 替代方案总览

> 目标：内存占用极低、响应极快的原生 Launchpad 替代应用。

## 结论（一句话）

采用 **C 核心逻辑 + Objective-C/AppKit 薄 UI 层**，用 AppKit 透明全屏窗口做网格，用全局鼠标监听做触发角，配置落本地 plist/JSON。

## 文档索引

| 文档 | 内容 |
|------|------|
| [01-tech-stack.md](./01-tech-stack.md) | 语言选型对比与最终推荐 |
| [02-architecture.md](./02-architecture.md) | 模块划分、进程模型、数据流 |
| [03-features.md](./03-features.md) | 功能规格（应用列表、布局、翻页、触发角） |
| [04-implementation.md](./04-implementation.md) | 关键实现路径、API、权限、坑点 |
| [05-project-structure.md](./05-project-structure.md) | 目录结构、构建方式、里程碑 |
| [06-config-schema.md](./06-config-schema.md) | 配置文件格式与默认值 |
| [07-agent-playbook.md](./07-agent-playbook.md) | 自动化开发任务卡与 Status |
| [08-layout-folders.md](./08-layout-folders.md) | 拖动排序与目录分组设计 + 开发计划 |
| [12-memory-perf.md](./12-memory-perf.md) | 内存与响应优化扫描 / P0–P2 |
| [13-menubar-memory.md](./13-menubar-memory.md) | 菜单栏系统剩余内存显示方案 |
| [14-growth-6m.md](./14-growth-6m.md) | 半年增长与变现计划（开源/内容/出海/Pro） |
| [15-hotcorner-zero-latency-memory.md](./15-hotcorner-zero-latency-memory.md) | 触发角零延迟 + 长时间低内存方案 |
| [15-plan.md](./15-plan.md) | Z0–Z8 任务卡（已完成） |
| [16-slim-warm-memory.md](./16-slim-warm-memory.md) | Slim Warm：hide 卸 blur + 更快 reclaim |
| [16-plan.md](./16-plan.md) | M1.2 / M1.3 / M1.1 任务卡（已完成） |
| [17-slim-icon-fast-show.md](./17-slim-icon-fast-show.md) | Slim Icon：控 Active 内存 + 热区/翻页快显 |
| [17-plan.md](./17-plan.md) | S0–S3 任务卡（已完成） |
| [18-overlay-icon-context-menu.md](./18-overlay-icon-context-menu.md) | Overlay 应用图标右键：打开/访达/钉住/移入组/卸载 |
| [18-plan.md](./18-plan.md) | O0–O3 任务卡（已完成） |
| [19-taskbar-audio-indicator.md](./19-taskbar-audio-indicator.md) | 任务栏声音指示 + 一键静音（14.2+ Process Tap） |
| [19-plan.md](./19-plan.md) | A0–A4 任务卡（已完成） |
| [20-taskbar-running-no-window.md](./20-taskbar-running-no-window.md) | 任务栏「无窗仍运行」芯片（主屏 RunningNoWindow） |
| [20-plan.md](./20-plan.md) | N0–N3 任务卡（已完成） |
| [21-taskbar-hide-chip.md](./21-taskbar-hide-chip.md) | 任务栏「隐藏任务芯片」：完全隐藏；右键「显示隐藏芯片」恢复 |
| [21-plan.md](./21-plan.md) | H0–H4 任务卡（已完成） |
| [22-taskbar-chip-locator.md](./22-taskbar-chip-locator.md) | 任务栏「快速定位芯片」：快捷键面板搜索/MRU/多屏 |
| [22-plan.md](./22-plan.md) | Q0–Q5 任务卡（已完成） |
| [25-menubar-countdown.md](./25-menubar-countdown.md) | 菜单栏倒计时：事件列表 / 循环 / 合并文字条 / 到期通知 |
| [25-plan.md](./25-plan.md) | C0–C6 任务卡 |
| [26-taskbar-corner-icons.md](./26-taskbar-corner-icons.md) | 任务栏右下角自定义图标：多图标 / 快捷键模拟 / 显隐删除 |
| [26-plan.md](./26-plan.md) | R0–R5 任务卡 |
| [27-overlay-recent-apps.md](./27-overlay-recent-apps.md) | Overlay「最近打开」独立横条（不位移固定网格） |

## 产品定位

| 维度 | 选择 |
|------|------|
| 平台 | macOS 13+（优先支持 Apple Silicon，兼容 Intel） |
| 形态 | 常驻菜单栏/后台 Agent + 按需全屏 Overlay |
| 交互 | 触发角 / 快捷键 / Dock 图标（可选）打开 |
| 风格 | 轻量、无 WebView、无 Electron、无 SwiftUI 重依赖 |

## 核心功能（MVP）

1. 扫描应用目录，展示已安装应用图标与名称，支持关键字过滤
2. 默认 **7×5** 网格，行列数可配置
3. 鼠标滚轮翻页（横向页切换）
4. 触发角：默认左上角移入即唤起

## 非目标（首期不做 / 已调整）

- iCloud / App Store 同步布局
- 文件夹嵌套（文件夹内再建文件夹）— 单层分组见 [08-layout-folders.md](./08-layout-folders.md)
- 多显示器复杂策略（首期：当前鼠标所在屏）
- 插件系统、主题商店

## 成功指标

| 指标 | 目标 |
|------|------|
| 常驻内存（未打开 Overlay） | ≤ 15–25 MB |
| Overlay 打开峰值 | ≤ 40–60 MB |
| 触发角 → 首帧可见 | ≤ 80–120 ms |
| 冷启动扫描（~200 个 App） | ≤ 300 ms（图标异步） |
| 关键字过滤 | ≤ 16 ms（纯内存字符串匹配） |
