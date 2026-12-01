# 小念头项目回收站

以当前工作区为基线。项目删除使用可恢复状态，念头继续使用原有软删除、恢复和彻底删除逻辑。

| 项目 | 修改位置 | 验收 |
| --- | --- | --- |
| 四处移入回收站 | [仓库提交](../ThoughtBoard/Data/BoardRepository.swift#L351) · [导航和共享提交](../ThoughtBoard/UI/BoardView.swift#L609) · [统一确认](../ThoughtBoard/UI/BoardSheets.swift#L880) | 首页长按、抽屉左滑、项目详情菜单和项目编辑页共用确认。空项目及包含已删除念头的项目分别核对提示。取消后项目仍在。详情确认后回首页。 |
| 状态保存及项目过滤 | [项目模型](../ThoughtBoard/Data/BoardRecords.swift#L34) · [项目状态与迁移](../ThoughtBoard/Data/BoardRepository.swift#L56) | 项目软删除清理置顶，念头归属、正文及状态保留。首页、抽屉、念头编辑和归类不显示已删除项目。新建与编辑表单重名检查采用同一份有效项目列表。仓库拒绝向已删除项目添加或转入念头。 |
| 完整导出 | [导出入口](../ThoughtBoard/Data/BoardRepository.swift#L396) | 核心测试确认导出含有效与已删除项目、对应念头和项目删除时间。 |
| 入口、列表及空态 | [抽屉入口](../ThoughtBoard/UI/BoardSheets.swift#L555) · [回收站页面](../ThoughtBoard/UI/BoardSheets.swift#L621) | 入口显示数量，0 时也可进入。列表是白底通栏，按删除时间新到旧。数量包括两种状态的念头，日期显示月日。空态显示「回收站是空的」，省略清空菜单。 |
| 恢复 | [仓库恢复](../ThoughtBoard/Data/BoardRepository.swift#L368) · [回收站行](../ThoughtBoard/UI/BoardSheets.swift#L724) | 右滑后先露出 54pt「恢复」，点按直接恢复。重开后项目仍在有效列表，原来已删除的念头仍在项目已删除区。 |
| 彻底删除、清空及回滚 | [级联事务](../ThoughtBoard/Data/BoardRepository.swift#L373) · [回收站确认](../ThoughtBoard/UI/BoardSheets.swift#L624) | 左滑后先露出 68pt「彻底删除」。确认前仍能看到项目，取消保留列表。确认后项目与念头一起删除。清空使用同一事务，重开后仍为空。核心测试注入恢复、彻底删除和清空故障，验证保存整体回滚。界面另外验证移入回收站失败时保留原页面和计数并提示。 |
