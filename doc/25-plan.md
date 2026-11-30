# 25-Plan — 菜单栏倒计时（自动化任务卡）

> 用户说「继续」「全自动开发」「做 C 计划」「按 25-plan」「倒计时」「Countdown」等 → 读下方 **Status**，执行第一个 `pending` 卡。  
> 设计：[25-menubar-countdown.md](./25-menubar-countdown.md)

## Status

| ID | 状态 | 备注 |
|----|------|------|
| C0 | done | Store + Item 模型 + JSON/debounce/上限；build OK（System/*.m 自动编入） |
| C1 | done | Scheduler 滚期+DidWake+stub notify；月末/工作日冒烟 OK；build OK |
| C2 | done | EditorWindow + 菜单「添加倒计时」+ 校验/上限；build OK |
| C3 | done | Formatter + 胶囊菜单行 + menuNeedsUpdate；build OK |
| C4 | done | 合并文字 StatusItem + 分钟对齐 + 共享菜单；build OK |
| C5 | done | Notifier + UserNotifications 链接 + 保存时请求授权；滚期保留 lastNotified；build OK |
| C6 | done | 文案齐全；UserNotifications 已链；方案验收勾选更新；build OK |

## 执行协议

1. **一次一卡**；验收后可立即下一张。  
2. 每卡结束：`./Scripts/build.sh` 必须通过（纯文档卡除外）。  
3. 禁止第三方库；不改 `doc/00`–`doc/06` 正文（overview 索引除外；config 新键可在实现卡同步 `06` 字段表若用户未禁止——本计划默认**实现卡可改 `MLConfigStore` 代码**，`doc/06` 正文仅在用户要求时改；可选总开关键名以 25 设计为准）。  
4. Commit 仅在用户明确要求时；message 用简体中文。  
5. 改完把 Status 标 `done` 并写备注。  
6. 遵守 peek 不变量：`.cursor/rules/taskbar-peek-invariants.mdc`（本功能不碰 taskbar）。  
7. 菜单栏**不做**真胶囊；胶囊仅菜单行。  
8. 菜单栏倒计时**合并为 1 个** StatusItem；`showInMenuBar` 上限 5；总条目上限 20。  
9. 到期：通知 + 循环滚期 / 非循环保留已到期。

---

## 任务卡

### C0 — `MLCountdownStore` + JSON（P0）

- **改**：
  - `Sources/System/MLCountdownStore.h/.m`（新建）
  - `Scripts/build.sh` / `project.yml`（登记源文件）
- **做**：
  1. 读写 `~/Library/Application Support/meoLaunch/countdowns.json`（version + items）
  2. CRUD：`add` / `update` / `remove`；`id` UUID；字段见 25 设计 §3
  3. 上限：总 ≤20；`showInMenuBar` 活跃 ≤5（enforce 在 add/update）
  4. `MLDebouncedSave`；`MLCountdownDidChangeNotification`
  5. path/目录创建失败时安全降级（空列表）
- **验收**：
  - `./Scripts/build.sh`
  - 可选：小冒烟或手动写读 JSON 往返（不强制独立 script）
- **禁止**：菜单 UI；StatusItem；通知；滚期算法（可先存原始 `dueAt`）

---

### C1 — 循环推进 + 到期检测 + 唤醒（P0）

- **改**：
  - `Sources/System/MLCountdownScheduler.h/.m`（新建；或并入 Store 旁独立文件）
  - 接入点预留：AppDelegate 启动 / DidWake（可先挂监听，UI 未就绪也可 process）
- **做**：
  1. `processDueEvents`：`now >= dueAt` → 标记需通知（本卡可先回调/记录，真正 UN 通知留给 C5）
  2. `none`：保持 `dueAt`，供 UI 显示 expired
  3. `daily|weekly|monthly|yearly|weekdays`：用 `NSCalendar` + item `timeZone` 滚到 `> now`（含月末夹断、工作日跳过周末）
  4. 写回 Store；避免裸秒数加法
  5. 监听 `NSWorkspaceDidWakeNotification` 补算
- **验收**：
  - `./Scripts/build.sh`
  - 逻辑可用单元式断言或注释化手工用例（月末/周末）在备注说明
- **禁止**：编辑窗；菜单胶囊；StatusItem 文案；真正弹通知横幅（可 stub「pending notify」）

---

### C2 — 编辑窗添加 / 编辑 / 删除（P0）

- **改**：
  - `Sources/UI/MLCountdownEditorWindow.h/.m`（新建）
  - `AppDelegate` 或 MenuController：入口方法（可先临时菜单项「添加倒计时…」无列表）
  - `MLStrings`（表单文案）
- **做**：
  1. 名称、日期时间、循环 popup、显示在菜单栏、保存/取消；编辑态删除
  2. LSUIElement：激活 + 合适 window level（同 Prefs）
  3. 校验：空名拒绝；工作日选周末则纠正到周一或拒绝并提示
  4. 达上限时友好失败
  5. 保存走 Store → DidChange
- **验收**：
  - `./Scripts/build.sh`
  - 手测：添加一条后 JSON 落盘
- **禁止**：胶囊菜单行完整 UI（C3）；菜单栏 StatusItem（C4）；UN 授权弹窗可顺带请求但非本卡重点

---

### C3 — 下拉菜单分区 + 胶囊行（P0）

- **改**：
  - `Sources/UI/MLCountdownMenuController.*`（或等价，挂到 AppDelegate 菜单）
  - `AppDelegate.m`：`NSMenuDelegate` / `menuNeedsUpdate:`
  - 胶囊行 `NSView`；`MLCountdownFormatter`（若尚未抽）
- **做**：
  1. 菜单顺序按 25 §2.1：现有项 → 分隔 → 倒计时列表 → 添加 →（管理）→ 分隔 → 退出
  2. 每行：胶囊名 + 剩余/已到期；tip = 到期时刻；点击 → 编辑窗
  3. 打开菜单时刷新剩余时间；排序：due 升序，已到期置底
  4. 操作：切换 showInMenuBar、删除（子菜单或按钮）
- **验收**：
  - `./Scripts/build.sh`
  - 手测：列表与编辑闭环
- **禁止**：菜单栏合并 StatusItem（C4）；完整通知（C5）

---

### C4 — `MLCountdownStatusController` 合并菜单栏文字（P0）

- **改**：
  - `Sources/System/MLCountdownStatusController.h/.m`（新建）
  - `AppDelegate`：注入、监听 Store/Scheduler、可选 `menubar.countdown.enabled`
  - `MLConfigStore` / Prefs（若做总开关）
- **做**：
  1. 合并 ≤5 条 `showInMenuBar` 未到期为 1 个 variable StatusItem
  2. 分钟对齐 timer；文案变化才更新 title；tip 列全量
  3. 无候选或总开关关 → `removeStatusItem`
  4. 点击绑定主菜单（或同菜单）
  5. 与 memory `%` 并存不冲突
- **验收**：
  - `./Scripts/build.sh`
  - 手测：勾选菜单栏后顶部出现文字；取消后消失
- **禁止**：改 peek；真胶囊绘制在 StatusItem 上

---

### C5 — `UNUserNotification` 授权与到期通知（P0）

- **改**：
  - Scheduler / 新建 `MLCountdownNotifier.*`
  - `Info.plist` 若需通知用途说明（按系统要求）
- **做**：
  1. 首次需要时请求授权
  2. 对本期 `dueAt` 只通知一次（`lastNotifiedDueAt`）
  3. 循环滚期后可再通知；拒绝授权时静默跳过横幅
  4. 与 C1 `processDueEvents` 接通；DidWake 补发
- **验收**：
  - `./Scripts/build.sh`
  - 手测（若可）：短到期触发通知
- **禁止**：提前提醒；EventKit

---

### C6 — 文案 i18n、构建收尾、验收清单（P0）

- **改**：
  - `MLStrings.m` 补全中英（或现有语言集）
  - `doc/25-menubar-countdown.md` 验收勾选可更新备注
  - 确认 `build.sh` / `project.yml` 源齐全
- **做**：
  1. 所有用户可见字符串走 `MLStrings`
  2. 语言切换后菜单/ tip 刷新
  3. 对照 25 §6 手测清单；Status 全部 done
- **验收**：
  - `./Scripts/build.sh`
  - 不回归 Overlay / taskbar peek
- **禁止**：新开二期功能（allDay / 提前提醒等）
