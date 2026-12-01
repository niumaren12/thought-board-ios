# 项目抽屉手势和拖拽撤销

- [x] [抽屉](../ThoughtBoard/UI/BoardSheets.swift#L541)标题区及空白处左滑关闭，项目行左滑仍只露出删除。点击删除后取消确认，项目仍存在。
- [x] [首页拖放归类](../ThoughtBoard/UI/BoardView.swift#L349)和[项目内排序](../ThoughtBoard/UI/ProjectDetail.swift#L415)复用现有提示条。撤销后的归属、计数、活动排序和念头顺序均已核对。仓库测试覆盖保存失败回滚及旧撤销失效。
- [x] iPhone 15 / iOS 27.2 模拟器通过 6 项界面测试，含实际拖放、左滑、撤销后的重启和既有回收站流程。49 项核心测试通过。
