# 本轮进度 · 快速记录 P1–P3

- [x] P1 通过已确认的测试门槛，提交至独立分支 `codex/quick-capture-p1`。Mac 与 iPhone 模拟器编译通过。
- [ ] P1 真机覆盖安装待用户验证。在 Xcode 用原团队为 ThoughtBoard 启用 `group.app.local.c53a19.thoughtboard`，备份旧库和草稿，保留签名回滚包，覆盖后核对旧念头。
- [x] P2 实施前基线为 5630091。核心 60/60 通过，iPhone 15 无界面全量 31/36 通过，失败是原始 5 项，无基线外失败。
- [x] P2 后台文字 Intent「记一个念头」复用未归类保存规则，等主应用准备好共享资料库后使用。4 项新增核心测试覆盖保存与创建时间、空白拒绝、同请求去重和共享库未准备的情形。iOS 构建产物包含两条 Intent 的元数据与简体中文短语。
- [x] P2 按已确认预览接入语音 Intent。仅明确入口自动录音，默认连续停顿 3 秒结束，支持点击结束或取消本次录音，开麦触感和实时转写。系统中断保留草稿，设备端中文不可用时切回键盘。`thoughtboard://capture?mode=voice` 为语音入口，`thoughtboard://capture` 为键盘入口。本机设置提供独立的提前授权入口。
- [x] P2 最终核心 71/71，含 Bonjour/TLS；Mac 编译通过。iPhone 15 无界面、硬件键盘沿用关闭设置，全量 34/39；新增 3 项全部通过，5 项失败与 P2 开工基线一致。回退用例在冷启动后保留落盘草稿，并在额外复测中确认输入框可以继续打字。核心用例覆盖运行中已键入文字。
- [ ] P2 按 [真机检查清单](docs/quick-capture-p2-device-checklist.md) 验证实际收音、快捷指令执行、停顿与噪音、权限、中断恢复、冷启动耗时及 Siri 中文识别。
- [ ] P3 前单独排查「麦克风移到键盘上方」类用例持续失败。对照模拟器键盘设置和真机布局，确认是模拟器键盘行为还是真实布局缺陷。

- [x] P3 独立分支基于 P2 提交 d34f60c。已确认验收真机为 iPhone 15 Pro Max（iOS 27.2.1），锁屏小组件、控制中心和操作按钮均受设备与系统支持。
- [x] P3 核心基线 71/71，含 Bonjour/TLS。界面对照采用相同父提交的 P2 完整结果 34/39，只有已登记的 5 项失败。
- [x] P3 提交前已恢复隔离 iPhone 15 的测试包安装并补跑完整界面回归，30/39 通过。9 项失败中，8 项有同为无界面的历史记录，另 1 项只有 Device Hub 打开时的历史失败。3 项语音快记用例全过，逐项对照见 [阶段 A 笔记](docs/quick-capture-stage-a.md)。
- [x] P3 控件 Intent 已独立声明，只有 AppIntents 依赖，主 App 接入现有语音流程。iPhone 模拟器和 Mac 已构建，共享文件以 iOS 17 为最低目标独立通过扩展模式编译。iPhone 元数据确认控件入口从 iOS 18 起可用，要求本机解锁，原有两条快捷指令登记保持一致。核心复测 71/71。
- [x] P3 两种单色锁屏小组件与控制中心控件的界面源码已接入，三处的辅助功能标签均为「语音快记」。扩展源码通过 iPhone SDK 检查和 iOS 17.0 最低目标的模拟器编译链接。
- [x] P3 Widget Extension Target 由 Xcode 配置并提交。iPhone 模拟器构建确认主 App 嵌入 iOS 17 扩展，Mac 构建通过。真机构建 20 的工程配置和签名产物已核对，App Group 权限由主 App 持有。

## 语音快记计时调整

- [x] 基于 P3 已提交的 `4a72f03` 建立独立分支 `codex/quick-capture-voice-timing`。首段非空转写后才开始算 3 秒停顿，随后有声采样重置计时。从开麦起，8 秒未出字提示继续说，15 秒始终无声且无转写时停麦，保留原草稿。三个时长都可配置。
- [x] 识别任务自行结束时保留已经收到的文字到原草稿，显示结束提示。再次录音需要新的语音入口。保存念头仍需主动发送。
- [x] 核心基线 71/71，改动后 75/75，均包含 Bonjour/TLS。新增用例覆盖延迟出字、无声提示与停麦、检测到声音以及按住录音时继续收音、系统结束后草稿保留。Mac 和 iPhone 模拟器版均已编译。
- [x] 初次 5 项语音界面测试卡在执行器安装，之后由阶段 A 的两轮完整 39 项补跑覆盖。
- [ ] 真机核对安静时的 8 秒提示和 15 秒停麦、首段转写后的停顿、背景噪音和系统识别到期。记录草稿是否可重开恢复，以及是否只在明确操作后才重新开麦。

## 阶段 A · 收尾与澄清

- [x] 阶段 A 基于构建 20 的语音源码 `73f3b10`。整理 3 秒、8 秒、15 秒常量。任务结束时停麦，草稿成功写入后提示可再次开麦。写入失败时保留页面文字，回到前台重试。收音时点日志仅用于 Debug。
- [x] 核心基线 75/75，改动后 76/76，均包含 Bonjour/TLS。新增草稿写入失败后保留正文、恢复写入的回归。Mac 和 iPhone 主 App Release 均编译成功，Release 产物中没有收音调试日志。
- [x] 阶段 A 完成两次 iPhone 界面全量回归。Device Hub 打开时，`73f3b10` 通过 31/39，`378591d` 通过 34/39，前后均无跳过。改动后 5 项失败均在本轮基线内，阶段 A 自动化回归通过。含完整 Widget 扩展配置的测试包运行仍待验。
- [ ] 真机待测系统识别任务到期、冷启动收音耗时，以及 [锁屏旧故障排查](docs/quick-capture-stage-a.md) 重新出现时的音频输入。

## 快速记录审查修订

- [x] 基于 `9898951` 补充文字快捷指令的首次打开提示、迁移后的回退警告和非空共享目录的迁移回归。
- [x] 核心基线 77/77，修订后 78/78，含 Bonjour/TLS。iPhone 模拟器主应用编译通过。新增测试确认共享目录内已有文件保留，旧库仍可读写，未标记迁移成功。
- [ ] 快捷指令 App 中显示新提示的真机核对待验。

## 阶段 B · P4 搜索

- [x] 独立分支 `codex/quick-capture-stage-b` 由 `378591d` 开工，审查后变基到 `9898951`。阶段 A 最新核心基线 77/77。阶段 A 的 iPhone 源码和界面用例与 `378591d` 相同，沿用该提交的 34/39 界面对照。
- [x] 首页放大镜进入独立搜索页，自动聚焦。正文搜索支持全角与半角匹配，排除回收站，显示摘要、项目或「未归类」和创建日期。遇到重复项目 ID 时沿用第一个名称。两种空状态均用等待式界面断言。
- [x] 从原念头编辑页返回时保留查询和结果。模拟器探针确认只在首次打开搜索时触发聚焦任务，探针已移除。返回首页恢复进入搜索前的键盘状态，并保持静默。
- [x] 变基后核心 81/81，含 Bonjour/TLS。Mac 与 iPhone 模拟器测试包编译通过。iPhone 15 打开 Device Hub 的全量界面结果 36/41，两项搜索用例通过。5 项稳定失败与基线相同，5 项波动用例均通过，无新失败或跳过。
- [ ] 真机 VoiceOver 朗读、实际麦克风状态与搜索并用待验。

[构建 17–20 真机验收历史](docs/quick-capture-device-history.md) 已从 P3 本地清单归档。

- [x] 主 App 和 Widget 共用 `Version.xcconfig`。iPhone 模拟器及 iPhone SDK Release 均内嵌扩展，主 App 和 Widget 的版本同为 `0.2.0 (2)`，无版本不一致警告。

## 语音快记默认手动结束

- [x] 将独立噪音分支变基到集成提交 `1489d35`，回退点为 `474fbf7`。
- [x] 接入默认关闭的「停顿自动结束」开关，重开 App 保留选择。开启时允许 3 秒静音或 5 秒转写不变停麦。两种模式均在 30 秒无转写时停麦，保留 50 秒上限、系统识别到期提示和自动停麦触感。
- [x] 用模拟语音服务覆盖双模式及默认 10 秒停顿后手动结束。提交前核心 89/89，iPhone 模拟器测试包编译成功。最终提交的构建、界面回归和扩展签名权限记录随本轮审查交付。
- [ ] 真机确认长停顿、实际中文转写和开麦/停麦触感。

## 新念头显示在列表顶部

- [x] 独立分支基于 `e0cee3d`。核对首页、项目内、快捷指令的写入与滚动，以及项目移入和拖拽规则。
- [x] 复用现有排序字段给新念头分配更小的值，首页、项目和 Mac 保存后定位到新条目，快捷指令复用统一写入。创建不改旧念头的排序值，同 ID 重试保持原位。
- [x] 核心基线 89/89，改动后 93/93，含 Bonjour/TLS。验证旧记录逐条不变、重开与重试、移入仍追加、手机新增和 Mac 重排同时发生、两端离线新建同序号。
- [x] 干净检出的核心测试再次通过 93/93，含 Bonjour/TLS。iPhone 模拟器测试包、Mac Debug、iPhone SDK Release 均编译通过，两个 iPhone 产物都嵌入 Widget。
- [x] 2026-12-12 从全新、前后干净的 `e303364` 检出完成 iPhone 15（iOS 27.2，24B8117）界面回归。使用先前在干净的 `4da3842` 检出编译的测试包，两提交只差 `todo.md`，应用和测试源码、工程配置完全一致。本轮重复编译在 I/O 等待中中止。
- [x] XCTest 结果包记录 43 项，36 项通过、7 项失败、0 项跳过。稳定失败为 `testChineseCompositionAndEmojiOnProjectDock`、`testIdeaEditorKeepsOperationsAtMaximumHeight`、`testLongDraftFillsWritingAreaAndFollowsNewInput`、`testPastingLongDraftIntoProjectKeepsAllText`、`testUnassignedLongDraftFillsAndScrolls`。波动失败为 `testDeltaHomeMenuAndNewProject`、`testHomeActivityOrderAndMoveToProjectTrash`。无新增失败。
- [x] `testNewIdeasAppearAtTopWithoutScrollingAfterSave` 通过。首页和项目长列表均从第二屏连续保存两条，自动显示新首条且顺序正确。项目重排的撤销、持久化和失败回滚用例也通过。
- [x] 关闭全部模拟器并重启 CoreSimulatorService 后，原 iPhone 15 随后完成 XCTest。备用运行时的新测试机在清理前后均曾卡在 LaunchServices 迁移阶段。
- [ ] 真机快捷指令和跨设备手工操作仍待验证。

## 空序号念头按创建时间倒序显示

- [x] 首页与项目列表的空序号组改按创建时间倒序，同时间按 ID 排列。Mac 与 iPhone 复用显示顺序。显式序号、项目复制规则、搜索、回收站及 JSON 导出沿用原有次序。
- [x] 核心测试 97/97（含 Bonjour/TLS）。验证真实文件中全部序号读取、刷新和重开后逐条一致，以及混合序号拖拽与撤销、同步快照归一化和三方合并、搜索、回收站及导出顺序。
- iPhone 模拟器测试包、Mac Debug、iPhone SDK Release、43 项界面回归及两个用例在前后提交各 5 次的记录，统一见本轮本地验收报告 `.build/legacy-idea-display-order/verification.md`。

## P0 收尾 · 项目复制全文

- [x] 项目复制使用 `activeIdeas(in:)`，三种范围与屏幕位置编号一致。含已删除时沿用有效念头后的续号，JSON 导出顺序保留。
- [x] `e622722` 核心 97/97，含 Bonjour/TLS。全新检出的 iPhone 模拟器测试包、Mac Debug 和 iPhone Release 均构建成功。
- [x] 完整 iPhone 界面回归 38/43，通过左缘返回和新增置顶。失败仅 5 项稳定用例。左缘返回已登记为波动项，证据见 [P0 收尾界面复验](docs/quick-capture-stage-a.md#p0-收尾界面复验)。

## 界面改版 P1a

- [x] 基于 P0 的 59fb90b 完成纯 Swift 主题和俏皮话模块。每天换色与俏皮话默认开启，本机保存开关与固定配色。
- [x] 核心测试 108/108，含 Bonjour/TLS。全新检出的 iPhone 模拟器测试包、Mac Debug、iPhone SDK Release 构建成功。
- [x] 完整界面回归 38/43 通过。5 项稳定失败与 P0 相同，波动失败和新增失败均为零。见 [P1a 阶段记录](docs/redesign-p1a.md#验证)。
- [x] P1a 已按用户安排完成自审。已核对第 1、2 和 7–12 号设计图。

## iPhone 界面回归基线

设备为隔离 iPhone 15 模拟器（iOS 27.2，Xcode 27.2）。以 [阶段 A 的稳定失败和波动项分组](docs/quick-capture-stage-a.md#界面基线分组) 为准。回归时稳定失败名单不得增加，波动项逐项单独标注。两组之外的失败单列排查，核心测试必须全部通过。下表保留历史运行条件及本轮实测。

| 运行 | Device Hub | 硬件键盘 | 通过 | 失败用例 |
| --- | --- | --- | --- | --- |
| e31f466 首轮全量 | 无界面 | 切换前，首轮未单独回读。之后首次打开 Device Hub 时为开 | 31/36 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText`<br>`testUnassignedLongDraftFillsAndScrolls` |
| e31f466 指定 5 项复测 | 打开 | 关，菜单已回读 | 1/5 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText` |
| P1 全量 | 打开 | 关 | 31/36 | `testDeltaCopyWithLargeTextAndLongProjectName`<br>`testDeltaHomeMenuAndNewProject`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testProjectInputWrapsWithinKeyboardDock`<br>`testUnassignedLongDraftFillsAndScrolls` |
| e31f466 新增失败对照 | 打开 | 关 | 2/5 | `testDeltaCopyWithLargeTextAndLongProjectName`<br>`testDeltaHomeMenuAndNewProject`<br>`testProjectInputWrapsWithinKeyboardDock` |
| P1 全量复跑 | 无界面 | 关，沿用最后一次回读设置 | 28/36 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testDeltaHomeMenuAndNewProject`<br>`testEditingVoiceReplacesSelectedWordAndDoneCommits`<br>`testHoldVoiceKeepsDraftUntilExplicitSave`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText`<br>`testUnassignedLongDraftFillsAndScrolls` |
| e31f466 新增失败对照 | 无界面 | 关，沿用最后一次回读设置 | 0/3 | `testDeltaHomeMenuAndNewProject`<br>`testEditingVoiceReplacesSelectedWordAndDoneCommits`<br>`testHoldVoiceKeepsDraftUntilExplicitSave` |
| P3 提交前全量 | 无界面 | 沿用关闭配置，本轮未在菜单回读 | 30/39 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testDeltaCopyWithLargeTextAndLongProjectName`<br>`testDeltaHomeMenuAndNewProject`<br>`testEditingVoiceReplacesSelectedWordAndDoneCommits`<br>`testHoldVoiceKeepsDraftUntilExplicitSave`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText`<br>`testUnassignedLongDraftFillsAndScrolls` |
| 阶段 A 基线 `73f3b10` | 打开 | 未单独回读硬件键盘勾选 | 31/39 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testDeltaCopyWithLargeTextAndLongProjectName`<br>`testEditingVoiceReplacesSelectedWordAndDoneCommits`<br>`testHomeActivityOrderAndMoveToProjectTrash`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText`<br>`testUnassignedLongDraftFillsAndScrolls` |
| 阶段 A 改动后 `378591d` | 打开 | 同一配置，未单独回读硬件键盘勾选 | 34/39 | `testChineseCompositionAndEmojiOnProjectDock`<br>`testIdeaEditorKeepsOperationsAtMaximumHeight`<br>`testLongDraftFillsWritingAreaAndFollowsNewInput`<br>`testPastingLongDraftIntoProjectKeepsAllText`<br>`testUnassignedLongDraftFillsAndScrolls` |

这套 UI 测试固定使用 `THOUGHT_BOARD_UI_TEST_STORE` 的测试专用数据库路径，未覆盖 P1 的迁移逻辑。迁移的验证依据是新增的 4 项核心测试与待完成的真机覆盖安装验证。P1 核心套件 60/60 通过（原有 56 项与新增 4 项）。

## 界面改版 P1b

- [x] 按设计稿接入首页项目标签、跨项目列表和语音快记页。详见 [阶段记录](docs/redesign-p1b-v1.md)。
- [x] 核心 109/109，三项构建通过，完整界面回归 38/43，稳定失败 3 项，波动失败 2 项，新失败 0 项。
- [ ] 真机检查和用户复核待完成。

## 界面改版 P1c

- [x] 更新项目、搜索、菜单和回收站并接入本机外观与语音设置。详见 [阶段记录](docs/redesign-p1c-v1.md)。
- [x] 核心 109/109，三项构建通过，完整界面回归 41/45，稳定失败 2 项，波动失败 2 项，新失败 0 项。
- [x] 用户确认构建 26 的项目全文复制顺序与屏幕一致，并确认继续 P2。未做升级后导出逐条比对。

## 界面改版 P2 · 整理

- [x] 基于已确认的 P1c 版本 `8d4beca` 开独立分支，按图 4、4b 和预览接入双标签、超过七天筛选、批量归类、软删除与整批撤销。详见 [阶段记录](docs/redesign-p2-v1.md)。
- [x] 核心 114/114，模拟器测试包、Mac Debug 和 iPhone Release 构建通过。完整界面回归 46/50，新增 5 项全过。稳定失败 2 项，波动失败 2 项，新失败 0 项，与 P1c 失败名单一致。
- [ ] 真机检查、用户审查和后续合并另行确认。

## 界面改版 P5 · 批量整理

- [x] 在既有多选工具栏加入转待办、合并备忘录，冻结选择后再提交，按原始创建时间预览，支持整批撤销。没有接入备选卡片流。
- [x] [设计与自审](docs/redesign-p5.md)。核心 138/138，覆盖筛选、原文与序号保留、整批回滚、撤销与跨端重试。三项构建和完整模拟器结果另附。
- [ ] 真机确认批量提醒、输入法、双向局域网同步和回收站恢复，未经授权不安装。

## 界面改版 P4 · 备忘录

- [x] 设计与自审见 [备忘录设计](docs/redesign-p4.md)。接入两列列表、标题和正文编辑、合并预览与撤销、搜索、Mac 和版本校验。
- [x] 核心 134/134，含旧库升级、标题冲突处理、保存和撤销回滚。各端编译与全量界面回归以随补丁交付的结果为准。
- [ ] 真机输入法、后台保存、旧设备混用及覆盖安装待获准后测试。

## 界面改版 P3 · 待办与提醒

- [x] 继承构建 30，补入随机色板的双向小幅拖动测试。P2.1 修正后独立检出 49/53，稳定 2、波动 2、新失败 0，未改动应用行为。
- [x] 自审设计及数据边界见 [待办设计与验证](docs/redesign-p3.md)。先用旧版模拟库验证无损升级、版本拒绝、三方合并和本地提醒计划。
- [x] 核心 127/127，修正未归类拖动与长按菜单冲突后，拖动归类和完成待办重开两项模拟器复测通过。
- [ ] 真机通知授权、实际送达、前后台切换和跨设备提醒复核，单独获准后进行。

## 界面改版 P2.1 · 项目操作与语音

- [x] 基于构建 27，归类置顶、18 色横滑、底部项目管理、仅编辑页右上角删除、轻量复制和输入条上方切换已接入。按住说话支持上滑取消、滑回继续，处理整句重复回传。
- [x] 核心 121/121，模拟器测试包、Mac Debug、iPhone Release 通过。完整界面回归 47/51，2 项稳定、1 项波动，1 项测试流程修正后复测通过。详见 [P2.1 验证记录](docs/redesign-p21-v1.md)。
- [x] iPhone 主图标换成确认的「多彩思维流」。构建 29 已覆盖安装并启动，前后草稿一致。
- [x] 构建 29 后的项目页调整。左侧「删除所有念头」二次确认后可恢复，右侧复制，多选删除改为红字，隐藏三横线并保留右侧拖动区。核心 121/121、iPhone Release 和模拟器测试包通过。首轮 9 项中 1 项发现多选时辅助功能仍能找到隐藏按钮，改为等高空白后项目页专项复测 9/9。构建 30 已无线覆盖，前后语音草稿逐字节相同，未做安装后导出核对。
- [ ] 真机核对实际中文收音、上滑手感和项目操作。

## 前一阶段 · Mac 版与局域网同步

目标：完成小念头 Mac 文字版及同一局域网的 iPhone 双向同步，先用隔离数据验收。

- [x] 确认 Mac 三栏界面，保留实施前源码快照。
- [x] 接入 Mac 新增、编辑、项目整理、删除恢复和复制。
- [x] 接入本地保存、局域网配对、断线重试与冲突处理。
- [x] 用隔离数据库验证 Mac 新建、重开回读和四种复制入口。
- [x] 用 Mac 和隔离 iPhone 模拟器上的样本程序验证双向同步及重开补传。
- [ ] 在可稳定执行交互的模拟器上补验 iPhone 编辑语音和拖归类撤销。
- [x] 真机获准后原地覆盖安装构建 16，核对启动、旧数据和未发送草稿。
- [ ] 在真机上完成二维码配对、首次导入和双向同步验收。

实施前基线为 `562e7e4`，源码快照位于 `.build/mac-lan-20261206/before-562e7e4.tar`。Mac 调试应用位于 `.build/mac-lan-20261206/mac/Build/Products/Debug/ThoughtBoard.app`，本机签名检查通过。

- 56 项核心测试全部通过，包括 Bonjour/TLS 本机往返、重复请求、断线重开、冲突保留、旧库读取和首次配对防覆盖。
- Mac 与 iPhone 模拟器各运行一份同步样本程序，验证从模拟器提交、Mac 续写、模拟器回读、Mac 新建及模拟器离线修改后重开同步，原记录 ID 保持一致。样本使用临时配对，真机扫码和局域网授权仍待验收。
- 2 项 Mac 界面测试通过。四个实际复制入口核对的是交给剪贴板的样本文字，使用隔离输出文件，正常运行通过系统剪贴板复制。
- iPhone 模拟器通过项目复制、项目回收站和首页模拟语音发送。拖归类撤销在本次源码和旧基线均未出现「撤销」。编辑语音在本次源码卡在找菜单，旧基线等待应用空闲时超时。旧基线测试启动期间，同一隔离模拟器的系统日历进程 `MobileCal` 被场景启动看门狗终止。
- 真机已由 `0.2.0 (15)` 原地升级至 `0.2.0 (16)`。覆盖前双份备份一致，签名与原团队、应用标识和目标设备匹配。升级后确认进程运行、新同步日志表存在、数据库完整，1 个项目和 44 条念头逐项一致，1 份草稿逐字节一致。
- 本轮备份与读回记录保存在 `.build/iphone-sync-20261206/`，未动过的底本为 `before-b/`，构建 15 回滚包为 `rollback/ThoughtBoard.app`。备份副本上验证了新旧模型回读。现用开发描述文件有效至北京时间 2026-12-09 01:20:42。

## 2026-12-02 真机记录

当时为构建 15 续签并覆盖安装，备份和安装后核对均包含 1 个项目、36 条念头和 1 份草稿。续签有效期记录为北京时间 2026-12-09 01:20:42。完整记录见 `562e7e4` 的 `todo.md`。

## P5.1a · 展开回收站项目并只读查看全文，精简复制菜单和标记今天

- [x] 基线核心 138/138，数据层不变。隔离模拟器回收站恢复、复制菜单、日期返回和待办完成 3/3。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.1b · 按首页标签顺序左右切换，保留草稿和滚动位置

- [x] 长滑翻页，卡片短滑仍需点按确认，全部页右滑才打开菜单。项目浏览使用独立草稿，轻点标签进入详情。模拟器翻页、拖放、短滑归类删除和置顶 4/4。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.1c · 项目支持拖入等等并按分区复制和同步

- [x] 等等默认展开，拖回正文或分区可移出。常规复制排除，复制全部单列，长按多选不加入口。核心 141 项通过，模拟器拖放、复制、排序撤销及重启 3 项通过。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.1d · 加入固定待办、逐日完成历史和手机提醒，支持双端同步

- [x] 固定待办最后接入，列表暂停和提醒分开控制。删除需确认，保留完成记录。含本地网络的核心测试 147 项通过，固定待办全流程与普通待办专项 2 项通过。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.2a · 保护等等，项目改为整卡拖动和按钮多选

- [x] 正文长按拖动、轻点编辑。滚出计数行后选择入口随工具栏显示。删除全部排除等等、待办和备忘录，提交前再核对。核心 148/148，隔离模拟器 11/11，覆盖滚动、拖放、撤销、失败重试及恢复。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.2b · 待办各时段常驻加号并带入所选日期和时段

- [x] 只改手机界面与测试，核心复用 148/148。普通转换通过，时段用例首次保存遇键盘动画，等待输入提交后复测通过，覆盖有任务、空时段和非今天。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.2c · 支持念头按间隔重复到完成，沿用原记录并同步停止提醒

- [x] 核心 151/151。模拟器 5/5，包括调整加号布局后的固定待办历史、次日显示、完成即停止、批量撤销。复用现有数据库字段，同步版本 6、导出版本 7，双端配套升级。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.2d · 修正停顿后叠字被纠正时的整句重复拼接

- [x] 改前 2 条模拟转写用例复现重复，改后含局域网的 154 项核心测试通过。只校正同段中间版本，保留独立时段的重复和原稿。真机中文识别效果待验证。
- [ ] 真机操作与覆盖安装另验，构建和完整回归见本次交付记录。

## P5.3 · 首页切换项目、全局搜索、待办日历与语音纠正

- [x] 输入条置于底栏上方，键盘升起时收起底栏。项目和「全部」「未归类」在同一页切换。项目多选和全部删除均保护「等等」，提交前再次核对。搜索匹配项目名、念头、待办和备忘录。
- [x] 周视图可连续翻周，月历和周视图显示未完成数量。时段加号减小、减淡，保留 44 点点击区域。
- [x] 用模拟转写复现停顿后叠字纠正、句首补全伴随同音词纠正这两类重复。仅处理同段识别的更新，保留原草稿和有独立时间范围的重复发言。
- [x] 核心基线 154/154，改后 159/159（含局域网，语音 52/52）。模拟器测试包、Mac Debug、未签名 iPhone Release 通过，主程序和内嵌小组件均为构建 35。
- [x] 隔离 iPhone 15 专项 13/13（8 + 5）。首轮两项新用例遇到键盘焦点和保存时机问题，改用隔离日历样本、等待项目名输入并收键盘后复测通过。四时段输入另测通过。未跑全部 66 项。
- [ ] 真机中文收音、停顿后继续说、主动重复、手势和键盘手感待验。未覆盖安装。

## P5.4 至 P5.9 · 日常使用优化

- [x] 语音快记显示最后 5 秒，未继续改字时能撤销刚结束的语音。模拟转写补测停顿前后仅相差一个字的完整短句。键盘草稿、旧念头的编辑和 Mac 新建及编辑草稿保留在本机，保存前不加入同步。
- [x] 修复同步等待回包时可能漏掉另一容器刚写入的快捷指令记录。合并前重读并保护未参与比较的记录。新建走单条更新，复用列表、计数和同步快照，空闲不重复写同步状态。空闲轮询从 4 秒逐步增至最多 12 秒。
- [x] 首页标签可排序。批量全选默认只含普通念头，另外勾选的待办、备忘录在确认时单独计数，确认后重新核对选中版本。「等等」受保护。常规复制提示跳过数，复制全部再次确认。
- [x] 待办短滑顺延和撤销、长按安排，通知默认隐藏正文，支持打开待办、完成及稍后提醒。按最近时间滚动安排，远期还有提醒时提示打开补排。搜索支持多词、类型筛选、复制、归类和清理历史。Mac 可搜索和分别看待办、备忘录，在项目内辨认「等等」。
- [x] SwiftPM 核心基线 159/159，优化后 170/170（含 Bonjour/TLS）。内存样本 50 个项目，1 千、5 千、1 万条时新建中位耗时分别从 37.88、187.39、370.28 毫秒降至 1.00、3.29、6.80 毫秒。每组十次读取的平均耗时中位数分别从 0.41、2.10、4.23 毫秒降至 0.04、0.21、0.51 毫秒。复测方法、通知覆盖范围及草稿位置见[使用与验收](docs/p54-p59-checklist.md)。
- [x] iPhone 模拟器测试包、Mac Debug 和未签名 iPhone Release 均编译通过，构建号通过命令指定为 36。主程序内含同版本 Widget 扩展。Mac 构建仍提示相机、语音识别、麦克风用途说明为空，iPhone 产物这三项均有说明。
- [x] 隔离 iPhone 15 首轮系统桌面退出，未执行。第二次执行 12 项有 7 项失败，修正标签手势、顺延误进编辑页、搜索聚焦、键盘等待和弹窗定位等问题。扩大复测 13/14，仅标签横滑后置顶未通过。改用系统长按识别后，置顶、点按、拖排、拖入归类、撤销及切页保留草稿 6/6 通过。两轮合计 17 项不同用例各自最后一次均通过，没有执行全部 70 项。
- [ ] 待真机核验中文识别、倒计时、提醒权限与锁屏操作、App 重开补排。Mac 草稿与快捷键需窗口实测，真机双向同步待验。本轮未覆盖安装。
