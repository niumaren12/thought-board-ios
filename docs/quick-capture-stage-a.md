# 阶段 A · 语音快记收尾

## 锁屏入口打开后没有转写

故障期间，锁屏入口可以打开小念头并显示「正在听」，但没有文字，随后提示没听清。同一台手机的 App 内按住说话和系统语音备忘录也没有收到声音。用户随后报告收音恢复。故障原因没有定位，期间没有针对这个故障部署代码修复。构建 20 此后才安装，改动的是停顿计时、无声停麦和识别结束后的草稿处理。

再次出现时，先用系统语音备忘录试录，再对照 App 内按住说话和锁屏入口，记录三者是否出字及当时的音频输入。若只有锁屏入口失败，再记录解锁后 App 是否进入「正在听」、切到前台的时序和所用入口。真机此次只验证了控制中心入口下的 3 秒、8 秒、15 秒行为，旧故障当时的设备日志和具体触发条件仍缺失。

## 识别任务到期

系统返回最后一批能用的转写时，先写入同一份草稿。任务结束后停麦，提示「草稿已保留，可再次开麦」，下一次由用户主动开麦。只有点发送才创建念头。如果草稿暂时无法写入，文字会留在当前页面并显示实际状态，回到前台后重试写入。核心测试模拟正常结束、出错和草稿写入失败，检查已有文字保留且没有开启新任务。连续说话至系统到期仍待真机验证。Apple 建议按约一分钟的限制设计。[Apple Speech 文档](https://developer.apple.com/documentation/speech/sfspeechrecognizer)

三个默认时长统一在 `VoiceCaptureState.QuickCaptureTiming`。3 秒从首段非空转写开始，之后检测到有声采样时重置。8 秒从开麦开始，仍无转写时显示提示。15 秒也从开麦开始，在语音快记从未检测到有声采样且无转写时停麦。

## 日志

只在 Debug 构建保留 `VoiceCapture` 的「语音快记已开始收音」，记录音频引擎启动成功的时点，用于测量冷启动到收音的耗时。日志为固定文本，没有插入变量或识别内容。Release 构建不编译这条日志。

## P3 历史界面基线对账

P3 提交前的 iPhone 15（iOS 27.2）无界面运行，39 项中通过 30 项。以下对照来自原版和 P1 的 XCTest 结果。历史的「9 项均在基线」采用了不同运行条件的用例名合集，同为无界面的历史记录能对应 8 项。

| 失败用例 | 较早结果 |
| --- | --- |
| `testChineseCompositionAndEmojiOnProjectDock` | 原版首轮、P1 无界面 |
| `testDeltaCopyWithLargeTextAndLongProjectName` | 原版 Device Hub 对照，缺少同条件的历史无界面对照 |
| `testDeltaHomeMenuAndNewProject` | 原版无界面对照、P1 无界面 |
| `testEditingVoiceReplacesSelectedWordAndDoneCommits` | 原版无界面对照、P1 无界面 |
| `testHoldVoiceKeepsDraftUntilExplicitSave` | 原版无界面对照、P1 无界面 |
| `testIdeaEditorKeepsOperationsAtMaximumHeight` | 原版首轮、P1 无界面 |
| `testLongDraftFillsWritingAreaAndFollowsNewInput` | 原版首轮、P1 无界面 |
| `testPastingLongDraftIntoProjectKeepsAllText` | 原版首轮、P1 无界面 |
| `testUnassignedLongDraftFillsAndScrolls` | 原版首轮、P1 无界面 |

原版首轮的硬件键盘状态没有在菜单回读。原版 Device Hub 对照在界面菜单确认硬件键盘关。P1 无界面和 P3 提交前全量沿用关闭配置，未在当次菜单回读。P3 全量结果来自接入 Widget Extension Target 前的源码。
