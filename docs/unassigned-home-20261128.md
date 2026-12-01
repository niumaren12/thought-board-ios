# 小念头未归类首页

2026-11-28 确认的首页定稿覆盖此前的项目列表和漂浮画布。验收在 iPhone 15、iOS 27.2 模拟器使用独立样本库。

## 变更与实测

| 范围 | 位置 | 结果 |
| --- | --- | --- |
| 首页结构、列表及滑动 | [BoardView.swift](../ThoughtBoard/UI/BoardView.swift#L78) | 确认单行问候与屏幕水平中线对齐，右上留空。卡片以 20pt 边距、12pt 间距排列，支持多行正文。首页为静态列表。第 18 张卡片滚到底后完整露出。全幅左滑只展开轻字「删除」，再点执行软删除并可撤销。卡片右滑只露出「归类」，确认项目后移入该项目。点卡片打开原念头编辑。 |
| 快速输入和长稿 | [BoardView.swift](../ThoughtBoard/UI/BoardView.swift#L78) · [CosmosStyle.swift](../ThoughtBoard/UI/CosmosStyle.swift#L107) | 空白发送键禁用。麦克风实测 58×58pt，发送键 44×44pt。问候和列表为撑满的长稿让出空间，输入框从菜单行下方延伸到键盘上沿。正文可见高度 372pt，框内滑动后可继续输入，已将 53 行草稿发送、重新打开并逐字比对。 |
| 语音发送 | [VoiceCaptureState.swift](../ThoughtBoard/Capture/VoiceCaptureState.swift#L165) · [SpeechCaptureService.swift](../ThoughtBoard/Capture/SpeechCaptureService.swift#L64) | 实际按压和松手接入模拟转写回调。两次松手连续写入同一草稿，列表仍有 4 条。点「↑」后只新增第 5 条，重开后仍在末尾。生产语音请求开启了自动标点。 |
| 抽屉、项目活动排序及删除 | [BoardView.swift](../ThoughtBoard/UI/BoardView.swift#L195) · [BoardSheets.swift](../ThoughtBoard/UI/BoardSheets.swift#L468) | 按钮、空白处和左缘右滑均可打开抽屉，可点击右侧遮罩关闭。核对石板蓝等项目原色和有效念头数量，新建接入原表单，本机数据导出和关于入口位于底部。新增项目前「书房」在第三位，添加念头后变为第一位。抽屉和项目详情共用删除确认，验证混合记录、仅已删除记录、空项目、取消、保存失败和重开。 |
| 项目详情和念头编辑 | [ProjectDetail.swift](../ThoughtBoard/UI/ProjectDetail.swift#L253) · [BoardSheets.swift](../ThoughtBoard/UI/BoardSheets.swift#L4) | 回归「选择」「复制」「删除项目」菜单、多选软删除、三种复制范围、双计数、已删除折叠、轻字滑动及项目返回。编辑页验证单行适配、长稿框内滚动、顶部完成、键盘上方居中的 72pt 麦克风，以及语音替换所选文字。 |
| 旧库与草稿 | [BoardRepository.swift](../ThoughtBoard/Data/BoardRepository.swift#L56) · [ThoughtBoardApp.swift](../ThoughtBoard/ThoughtBoardApp.swift#L64) · [BoardView.swift](../ThoughtBoard/UI/BoardView.swift#L247) | 旧系统自动生成且沿用原名称和颜色的「未分类」回归首页归属。记录标识、正文、原语音文本、时间和软删除状态均通过旧 SQLite 样本核对。手动新建的同名项目和改过名称或颜色的项目继续保留。旧草稿冲突时先呈现原首页草稿，用户显式保存后再恢复另一份。 |
