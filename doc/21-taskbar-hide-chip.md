# 21 — 任务栏「隐藏任务芯片」（H-Plan）

> 右键可将某应用标记为「隐藏任务芯片」：该应用**立刻从任务栏消失**（含有窗芯片）；通过任务栏右键「显示隐藏芯片」子菜单或 Prefs 恢复。  
> 自动化任务卡：[21-plan.md](./21-plan.md)

相关：任务栏基线 [10-taskbar.md](./10-taskbar.md)、右键菜单 [11-taskbar-context-menu.md](./11-taskbar-context-menu.md)、无窗仍运行 [20-taskbar-running-no-window.md](./20-taskbar-running-no-window.md)、peek 不变量 `.cursor/rules/taskbar-peek-invariants.mdc`。

---

## 1. 目标与非目标

### 目标（MVP）

| 能力 | 行为 |
|------|------|
| 隐藏 | 芯片右键「隐藏任务芯片」→ 将该 app `path` 记入隐藏集并持久化；**立刻**从任务栏移除该 path 全部芯片 |
| 完全不显示 | path ∈ 隐藏集 → **不产出** `RunningWindow` / `RunningNoWindow` / `PinnedOnly`（任何屏） |
| 恢复 | 任务栏右键「显示隐藏芯片」子菜单选中该项 → `unhidePath`；有打开窗口则窗口芯片重现 |
| 多窗一致 | 隐藏按 **app path**（与钉住同粒度）；同 app 任一窗口芯片操作即影响该 path |

### 非目标

- 按 `windowID` / 单窗口隐藏
- 改左键 activate / soft-min / peek 语义
- 改变 `windowChipCount*`（仍只计 `RunningWindow`）
- 第三方库

> Prefs「已隐藏的任务芯片」与任务栏右键「显示隐藏芯片」均可恢复。

---

## 2. 产品语义（一句话）

**隐藏 =「该 app 完全不占任务栏」；恢复后有窗才再出窗口芯片。**

与钉住正交：

| 钉住 | 隐藏 | 全局有窗 | 主屏表现（示意） |
|------|------|----------|------------------|
| 否 | 否 | 否 | `RunningNoWindow`（进程在） |
| 否 | **是** | 任意 | **无芯片** |
| 是 | 否 | 否 | `RunningNoWindow`（pinned）或次屏 `PinnedOnly` |
| 是 | **是** | 任意 | **无芯片** |
| 否/是 | 否 | **是** | 各屏 `RunningWindow` |

---

## 3. 数据与持久化

### 3.1 Store

新建 `MLTaskbarHideStore`（镜像 `MLTaskbarPinStore` 瘦实现）：

| 项 | 约定 |
|----|------|
| 文件 | `~/Library/Application Support/meoLaunch/taskbar_hidden_chips.json` |
| 格式 | `{ "hidden": [ "/Applications/Foo.app", ... ] }` |
| API | `isHidden:` / `hidePath:` / `unhidePath:` / `hiddenPaths` / load·save·scheduleSave |
| 匹配 | `stringByStandardizingPath`；与 pin 相同的 path 规范化 |
| 通知 | `MLTaskbarHideDidChangeNotification` → Controller 全屏 `rebuild` |

不进 Core C；不与 `MLConfigStore` 混写。

### 3.2 芯片字段（可选）

`MLTaskbarItem` 可增加 `BOOL taskChipHidden`（rebuild 时从 store 写入），供菜单切换文案；**合并过滤以 store 为准**，不以 chip 字段为权威。

---

## 4. 合并规则（改动点）

在现有 `rebuildItemsForBar:`（见 10 / 20）上增加过滤，顺序建议：

1. 收集本屏窗口 → `RunningWindow` 前：若 `hideStore isHidden:path` → **跳过**。
2. 产出 `PinnedOnly` 前：若 hidden → **跳过**。
3. 产出 `RunningNoWindow` 前：若 hidden → **跳过**。
4. 主屏 / 次屏同一判定。

伪代码：

```text
BOOL suppressHiddenChip(path):
  return [hideStore isHidden:path]

if (would emit RunningWindow || PinnedOnly || RunningNoWindow) && suppressHiddenChip(path):
  skip
```

隐藏态**不**增加新 `kind`。

---

## 5. 右键菜单

### 5.1 结构（窗口操作与 MeoLaunch 之间）

```text
关闭
最小化 / 还原
进入全屏 / 退出全屏
────────
钉住 / 取消钉住
隐藏任务芯片                 ← 本功能（隐藏后芯片立刻消失）
────────
显示隐藏芯片 ▸               ← 空白栏 / 芯片右键均有；列出已隐藏 app
  Foo.app
  Bar.app
显示搜索按钮
显示「显示桌面」按钮
────────
MeoLaunch ▸
```

### 5.2 文案与可用性

| 条件 | 菜单标题 | enabled |
|------|----------|---------|
| 芯片有有效 `path` 且未隐藏 | 隐藏任务芯片 | 启用 |
| 「显示隐藏芯片」子菜单 | 各已隐藏 app 显示名 | 有隐藏项时可点；空则灰显「暂无隐藏芯片」 |

新增 `MLTaskbarMenuActionHideChipToggle` / `UnhideHiddenChip`；View 组菜单，Controller 调 hideStore 后 rebuild。

### 5.3 文案 key

- `taskbar.hide_chip` / `taskbar.show_chip`
- `taskbar.show_hidden_chips` / `taskbar.hidden_chips_empty`

---

## 6. 恢复路径

1. **任务栏右键**：「显示隐藏芯片」子菜单选中 → `unhidePath` → 通知 rebuild；有窗则窗口芯片重现。  
2. **Prefs**：设置 →「已隐藏的任务芯片」列表选中 →「显示任务芯片」。  
3. **钉住被抑制**：隐藏期间裸 Pin / NoWindow 也不显示；unhide 后按原合并规则恢复。

---

## 7. 交互与副作用边界

| 项 | 约定 |
|----|------|
| 左键 | 不变 |
| Peek | 隐藏只少 idle 芯片；全关窗仍可用户武装 peek；不改 freeze 语义 |
| 拖拽 | 无额外规则；被抑制的 path 本来不可见 |
| 音频 | 有窗芯片上角标逻辑不变；无芯片则无角标 |
| 关闭进程（NoWindow） | 隐藏后无 NoWindow 芯片时，用户不能从任务栏结束该进程（可接受；可用其他方式） |

---

## 8. 模块与改动文件

```
MLTaskbarHideStore          Sources/System  — 隐藏 path 集 + JSON
MLTaskbarController+Items   Sources/UI      — rebuild 过滤 idle 芯片
MLTaskbarView               Sources/UI      — 菜单项 + enum
MLTaskbarController+WindowActions — HideChipToggle 分发
AppDelegate                 注入 hideStore（与 pinStore 并列）
MLStrings                   中英文案
```

| 文件 | 改动 |
|------|------|
| `Sources/System/MLTaskbarHideStore.h/.m` | 新建 |
| `Sources/UI/MLTaskbarController*.{h,m}` | 持有 store；过滤；菜单 action |
| `Sources/UI/MLTaskbarView.h/.m` | enum + 菜单项 |
| `Sources/App/AppDelegate.m` | 创建/注入 store |
| `Sources/System/MLStrings.m` | keys |
| `Scripts/build.sh` / `project.yml` | 登记新 `.m` |
| `doc/10-taskbar.md` / `11-…` / `00-overview` | 交叉引用 |
| 可选 | peek smoke 补一条「hidden 不产出 NoWindow」headless 断言 |

---

## 9. 手测清单（里程碑结束）

1. 有窗 app：右键「隐藏任务芯片」→ 窗口芯片立刻消失；进程/窗口仍在。  
2. 任务栏空白处（或任意芯片）右键 →「显示隐藏芯片」→ 选中该 app → 窗口芯片重现。  
3. 已钉住 app：隐藏后无 Pin / NoWindow / 窗口芯片；unhide 后按原规则恢复。  
4. Prefs「已隐藏的任务芯片」与任务栏子菜单列表一致。  
5. 隐藏不影响：peek 用户武装语义；仅少芯片。  
6. `./Scripts/build.sh` + `./Scripts/taskbar_peek_smoke.sh` 全绿。

---

## 10. 与既有 Plan 关系

- **高于**已全部 done 的 20/19/18/…：本里程碑用 `doc/21-plan.md` 排队。  
- 不回退 N-Plan 行为：未隐藏 path 仍按 20 文档；隐藏 path 三类芯片均抑制。
