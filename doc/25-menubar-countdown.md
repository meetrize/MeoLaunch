# 25 — 菜单栏倒计时（Countdown / C-Plan）

> 在 MeoLaunch 状态栏下拉中管理命名截止时刻；可选钉到菜单栏以原生等宽文字显示；菜单内用胶囊标签列出全部事件。到期发系统通知；循环自动滚下一期；非循环保留「已到期」并可删除。  
> 状态：**已实现**（C0–C6，2026-11-30）；任务卡：[25-plan.md](./25-plan.md)；自动化规则：`.cursor/rules/menubar-countdown-c-plan.mdc`。

相关：菜单栏内存 [13-menubar-memory.md](./13-menubar-memory.md)、配置索引 [06-config-schema.md](./06-config-schema.md)（本功能列表数据**不**进 `config.json`）、持久化先例 `MLTaskbarHideStore` / `taskbar_hidden_chips.json`。

**已锁定决策（2026-11-30）**

| 项 | 选择 |
|----|------|
| 菜单栏外观 | **原生等宽文字**（如 `假期 3天12:05`），不做系统栏真胶囊 |
| 胶囊标签 | **仅下拉菜单**自定义 `NSView` 行：浅底/白底黑字胶囊名 + 剩余时间 |
| 到期 | **系统通知**；循环 → 滚下一期；非循环 → 保留「已到期」+ 可删 |

---

## 1. 目标与非目标

### 1.1 产品语义（一句话）

**倒计时 = 本地持久化的「命名截止时刻」列表；可选钉在菜单栏；菜单内始终可浏览 / 增删改。**

### 1.2 目标（MVP）

| 能力 | 行为 |
|------|------|
| 添加 | 状态栏图标下拉 →「添加倒计时…」→ 独立编辑小窗 |
| 菜单列表 | 下拉独立分区，列出全部事件（胶囊名 + 剩余 / 已到期） |
| 菜单栏条 | 仅 `showInMenuBar == YES` 且未到期（或循环已滚期）的条目，**合并为 1 个**原生文字 StatusItem |
| Hover | 菜单栏 tip / 菜单行 tip：完整到期本地日期时间 |
| 循环 | `none` / `daily` / `weekly` / `monthly` / `yearly` / `weekdays`（周一–五） |
| 到期 | 对本期通知一次；循环算下一期并继续；非循环标已到期仍可在菜单看到并可删 |
| 休眠补算 | 唤醒后补滚期与补发错过的通知 |

### 1.3 非目标（首期不做）

- iCloud / 多设备同步、日历（EventKit）导入或双向同步
- 提前提醒（T-1 天 / T-1 小时）— 二期可加 `remindOffsets`
- 秒级刷新（菜单栏按**分钟**对齐即可）
- 系统栏像素级白胶囊黑字、Emoji 主题包
- 全天事件（无具体时刻）— 首期强制时刻；二期可 `allDay` → 当天 23:59:59 本地
- 改 Overlay / 任务栏 peek / soft-min / 芯片语义
- 第三方库（CocoaPods / SPM）

### 1.4 降级与无法保证

| 期望 | 现实 |
|------|------|
| 系统栏白胶囊黑字且深浅色一致 | **不做**；原生文字 + 菜单内胶囊 |
| 无限多条钉菜单栏 | 上限 + **合并 1 条** StatusItem |
| 未授权通知仍弹横幅 | 功能可用，仅无横幅；可在 tip/菜单注记 |
| 与日历 App 同步 | 首期不做 |

---

## 2. 交互与 UI

### 2.1 状态栏图标下拉菜单

扩展现有 `AppDelegate` `-setupStatusItem` 菜单；改为 `NSMenuDelegate` / `menuNeedsUpdate:`，打开时刷新剩余时间。

建议顺序：

1. 显示启动器 / 重试触发角 / 偏好设置（现有）
2. **分隔线**
3. **倒计时**分区标题（disabled 小节标题，或无条目时省略标题仅保留「添加」）
4. 每条倒计时：自定义 view — `[胶囊名]  3天 12:05`；已到期用灰字「已到期」
5. 「添加倒计时…」
6. 有条目时：「管理倒计时…」（打开 Prefs 小节或同一编辑列表小窗；可选但推荐）
7. **分隔线**
8. 退出

**胶囊行（菜单内）**

- `NSView` + 圆角标签（白/浅底黑字）+ 右侧等宽剩余时间
- 左键单击行 → 打开编辑窗
- 子菜单或附加操作：切换「显示在菜单栏」、删除
- `accessibilityTitle` = 名称 + 剩余 + 到期时刻
- 排序：未到期按 `dueAt` 升序；已到期（非循环且 `now >= dueAt`）置底

打开 Overlay 等需 key window 的动作时，继续沿用现有 `dispatch_async` 延后，等状态菜单 dismiss 后再出窗。

### 2.2 菜单栏文字条

新建 `MLCountdownStatusController`（镜像 `MLMemoryStatusController`）：

| 项 | 规格 |
|----|------|
| 形态 | `NSVariableStatusItemLength`；等宽数字字体 ~13pt |
| 合并 | **始终最多 1 个** StatusItem；多条用 ` · ` 拼接 |
| 候选 | `showInMenuBar` 且**未**处于非循环已到期；按 `dueAt` 升序，最多 **5** 条参与合并 |
| 截断 | 单条名称菜单栏显示截断约 6–8 字；合并总长过长再整体截断；完整内容放 `toolTip` |
| 刷新 | **60s** + 对齐下一分钟边界；仅文案变化时写 `button.title` |
| 点击 | 绑定与主图标**同一** `NSMenu`（或弹出同一菜单），避免点了无反应 |
| 关闭 | 无候选时 `removeStatusItem`；可选总开关关闭时同理 |

**剩余时间格式**（菜单栏与菜单共用 formatter）：

| 剩余 | 显示 |
|------|------|
| ≥ 1 天 | `N天 H:MM`（实现可选用更短 `N天`；文档默认带时分） |
| &lt; 1 天 | `H:MM` |
| &lt; 1 小时 | `0:MM` 或 `M分`（实现取一种并 i18n） |
| 非循环已到期 | **不进**菜单栏合并条；菜单内显示「已到期」 |

示例：`假期 3天12:05 · 发薪 12:05`  
Tip 示例：每行 `假期 · 2026-12-25 09:00`（本地时区格式化）。

与 `menubar.memory_free` 文字项可并存；倒计时项紧邻 MeoLaunch 图标一侧即可。

### 2.3 添加 / 编辑表单

`MLCountdownEditorWindow`：独立小窗，`NSStatusWindowLevel + 1`，LSUIElement 下 `orderFrontRegardless` + `activateIgnoringOtherApps:`（同 Prefs）。

| 字段 | 规则 |
|------|------|
| 事件名称 | 必填；trim 后非空；建议 ≤ 40 字 |
| 到期日期时间 | `NSDatePicker`；默认「明天 09:00」本地 |
| 循环 | 关闭 / 每天 / 每周 / 每月 / 每年 / 工作日 |
| 显示在菜单栏 | 默认开；若已达菜单栏上限（5）则保存时提示并拒绝打开，或自动关并说明 |
| 提前显示 | 勾选菜单栏后可选：始终 / 提前 15m·30m·1h·3h·6h·12h·1d·3d·7d；仅剩余时间 ≤ 该窗口时才进系统栏合并条（下拉菜单仍始终列出） |
| 按钮 | 保存 / 取消；编辑态另提供删除 |

**工作日创建校验**：若 `repeat == weekdays` 且所选到期落在周六/日 → 保存前纠正到下一周一同一时刻，或拒绝并提示（实现取纠正并 toast/提示一种即可）。

校验：空名称拒绝；过去时刻 + 非循环 → 允许保存为「已到期」，可选立刻走通知路径一次。

### 2.4 到期通知

- API：`UNUserNotificationCenter`
- 首次需要通知时请求授权；拒绝后功能其余部分仍可用
- 每条对**这一期** `dueAt` 只通知一次，字段 `lastNotifiedDueAt`（或等价）防抖
- 循环滚期后新 `dueAt` 可再通知
- 标题 = 事件名；正文 = 到期时间文案或「已到期」
- 唤醒：`NSWorkspaceDidWakeNotification` 触发一次 `processDueEvents`

---

## 3. 数据模型与持久化

### 3.1 文件

路径：`~/Library/Application Support/meoLaunch/countdowns.json`  
（可与其他 Store 一样支持测试用环境变量覆盖，若项目已有惯例则跟随。）

```json
{
  "version": 1,
  "items": [
    {
      "id": "uuid",
      "title": "假期",
      "dueAt": "2026-12-25T09:00:00+08:00",
      "timeZone": "Asia/Shanghai",
      "repeat": "none",
      "showInMenuBar": true,
      "menuBarLeadSeconds": 3600,
      "createdAt": "2026-11-30T10:00:00+08:00",
      "updatedAt": "2026-11-30T10:00:00+08:00",
      "lastNotifiedDueAt": null
    }
  ]
}
```

`repeat` 枚举：`none` | `daily` | `weekly` | `monthly` | `yearly` | `weekdays`。

### 3.2 Store API（`MLCountdownStore`）

镜像 `MLTaskbarHideStore` 瘦实现：

| API | 说明 |
|-----|------|
| `items` / `itemWithId:` | 只读快照 |
| `addItem:` / `updateItem:` / `removeItemWithId:` | CRUD；enforce 上限 |
| `scheduleSave` | `MLDebouncedSave` ~300ms |
| 通知 | `MLCountdownDidChangeNotification` |

上限：

| 项 | 值 |
|----|----|
| 总条目 | ≤ **20** |
| `showInMenuBar == YES` 且未到期 | ≤ **5** |

列表数据**不**写入 `config.json`。可选总开关：

```json
"menubar": {
  "countdown": {
    "enabled": true
  }
}
```

默认 `true`；关闭则不创建菜单栏 StatusItem、不跑分钟 timer（菜单内列表与编辑仍可用，或一并隐藏——实现推荐：**总开关只影响菜单栏条与后台到期 timer/通知调度；菜单「添加/列表」仍可用**，以免误关后无法管理。若实现更简单，总开关也可同时隐藏菜单分区，须在 Prefs 可再打开）。

**推荐语义**：`menubar.countdown.enabled` 仅控制菜单栏 StatusItem + 分钟刷新；Store / 菜单分区 / 通知调度始终可用。

### 3.3 时区

- 创建时写入 `timeZone` = 当时 `localTimeZone.name`
- 显示与滚期均用该时区的 `NSCalendar`，避免旅行时 silently 漂移

### 3.4 循环推进算法

当 `now >= dueAt`（对每条）：

1. 若尚未对当前 `dueAt` 通知过 → 发通知，写 `lastNotifiedDueAt = dueAt`
2. 若 `repeat == none` → **不改** `dueAt`；UI 视为 expired；菜单栏剔除
3. 否则在 `dueAt` 上反复加一个周期直到 `dueAt > now`（防休眠错过多期）：
   - `daily`：`dateByAddingUnit:NSCalendarUnitDay value:1`
   - `weekly`：`WeekOfYear` +1
   - `monthly`：`Month` +1，日夹断（1/31 → 2/28 或 2/29）
   - `yearly`：`Year` +1，夹断（2/29 → 2/28 非闰年）
   - `weekdays`：`Day` +1，若落到周六/日则继续加到周一
4. 持久化更新后的 `dueAt` / `updatedAt`

**禁止**裸 `24 * 3600` 秒加法。必须用 `NSCalendar` + item `timeZone`。

到期检测入口建议：`MLCountdownScheduler`（可并入 Controller）在启动、分钟 timer、DidWake、Store 变更后调用 `processDueEvents`。

---

## 4. 架构落点

```mermaid
flowchart LR
  Menu[StatusIcon_NSMenu] --> Form[MLCountdownEditorWindow]
  Menu --> Store[MLCountdownStore]
  Form --> Store
  Store --> JSON[countdowns.json]
  Store --> Ctrl[MLCountdownStatusController]
  Ctrl --> BarItem[Merged_Text_StatusItem]
  Sched[MLCountdownScheduler] --> Store
  Sched --> Notif[UNUserNotificationCenter]
  Timer[MinuteAlignedTimer] --> Ctrl
  Timer --> Sched
  Wake[DidWake] --> Sched
```

| 模块 | 职责 |
|------|------|
| `MLCountdownStore` | JSON CRUD、上限、`DidChange` |
| `MLCountdownScheduler` | 到期检测、滚期、触发通知（可与 Controller 合并文件，逻辑需可测） |
| `MLCountdownStatusController` | 合并菜单栏文字 + tip；分钟 timer；启停 StatusItem |
| `MLCountdownMenuController` | 动态菜单分区、胶囊行、添加/编辑入口 |
| `MLCountdownEditorWindow` | 添加/编辑/删除表单 |
| `MLCountdownFormatter` | 剩余时间 / 到期 tip 字符串（供栏与菜单共用） |
| `AppDelegate` | 注入、挂菜单 delegate、语言切换刷新 |
| `MLStrings` | 全部用户可见文案 |
| `MLPrefsWindow`（可选） | 总开关 + 简易管理表（镜像 Hidden chips） |
| `MLConfigStore` | 仅 `menubar.countdown.enabled` |

不碰 Core C；不引入第三方库；**不改** taskbar / peek 路径。

### 4.1 参考实现落点

| 先例 | 用途 |
|------|------|
| `Sources/System/MLMemoryStatusController.*` | 可变长文字 StatusItem + timer + remove |
| `Sources/System/MLTaskbarHideStore.*` | Application Support JSON + debounce + notification |
| `Sources/App/AppDelegate.m` `-setupStatusItem` | 主菜单扩展点 |
| `Sources/UI/MLPrefsWindow.m` | LSUIElement 下窗口激活、表单布局 |

### 4.2 预告改动文件

- 新建：`MLCountdownStore.*`、`MLCountdownStatusController.*`、`MLCountdownEditorWindow.*`、菜单/格式化/调度辅助
- 改：`AppDelegate.m`、`MLStrings.*`、`Scripts/build.sh` / `project.yml`、可选 `MLConfigStore` / `MLPrefsWindow`
- 文档：本文件、`25-plan.md`；`00-overview` **仅索引行**

---

## 5. 更好的交互（已纳入）

1. 菜单栏**合并一条**，完整列表只在下拉 — 符合轻量与菜单栏空间现实  
2. 胶囊只在菜单行 — 满足标签视觉且不破坏系统栏  
3. 「添加」用独立小窗，不在 `NSMenu` 内嵌表单  
4. 非循环已到期保留在菜单，避免静默消失  
5. 「工作日」与「每周」分开，语义清晰  

---

## 6. 验收（方案级 / 手测）

- [x] `./Scripts/build.sh` 通过（C0–C6 实现落盘）  
- [ ] 添加后菜单可见胶囊行；勾选菜单栏后顶部出现原生文字倒计时  
- [ ] 多条 `showInMenuBar` 合并显示；tip 含各到期时刻  
- [x] 日/周/月/年/工作日滚期正确（月末夹断、周末跳过 — C1 冒烟）  
- [ ] 到期发通知；非循环变已到期且仍可删；循环自动下一期  
- [ ] 关盖休眠后再开，错过的到期会补通知并滚期  
- [x] Idle 不因 1s 狂刷新升温（分钟对齐 timer）  
- [ ] 不回归 Overlay / taskbar peek（手测）  

---

## 7. 二期候选（不写进 C0–C6）

- `allDay` 全天事件  
- `remindOffsets` 提前提醒  
- Prefs 完整管理表拖拽排序  
- EventKit 只读导入  
- 菜单栏单条「紧凑模式」仅显示最近一条  
