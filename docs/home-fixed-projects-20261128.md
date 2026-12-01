# 小念头首页固定项目卡片与展开

按已确认的 `xiaoniantou-expanded-projects-with-input-preview.png` 实现。

| 项目 | 修改位置 | 验收 |
| --- | --- | --- |
| 折叠首页 | [首页与未归类列表](../ThoughtBoard/UI/BoardView.swift#L83) | 未归类列表滚到第 18 条时，前四张项目卡片的坐标保持固定，末条卡片完整位于输入栏上方。问候语的水平中心与屏幕中心一致。 |
| 展开和收起 | [展开入口及项目区](../ThoughtBoard/UI/BoardView.swift#L196) | 5 个项目显示「折叠 1 个」，展开全部可见且没有滑块。24 个项目显示「折叠 20 个」，展开左上只写「收起」，用细线和浅底的「其余项目」区分隐藏项。 |
| 项目区滚动和输入 | [项目滚动](../ThoughtBoard/UI/BoardView.swift#L591) | 在 iPhone 15 模拟器上实测整个项目区上下滚动，拖滑块在 0% 和 100% 之间往返。末个项目和底部输入栏都完整可见。展开时输入一条念头并发送，收起后该念头显示在未归类末尾。 |
| 手动置顶和最近编辑 | [项目卡片](../ThoughtBoard/UI/BoardView.swift#L276) · [仓库持久化与排序](../ThoughtBoard/Data/BoardRepository.swift#L270) | 展开后可长按原来折叠的项目将其置顶，重开后位置保留，取消置顶后恢复活动排序。最新手动置顶排在前面，编辑项目或新增念头会刷新未手动置顶项目的次序。 |
| 已有操作 | [界面测试](../ThoughtBoardUITests/ThoughtBoardUITests.swift#L5) | 回归抽屉与新建、拖放和滑动归类、编辑页取消归类、项目删除与活动排序、长稿滚动和模拟语音松手保留草稿。 |
