# 小念头项目与编辑交互调整

以当前工作区的首页固定四张项目卡、展开滚动和手动置顶为基线。

| 项 | 修改位置 | 验收 |
| --- | --- | --- |
| 1. 展开分隔 | [首页全部项目](../ThoughtBoard/UI/BoardView.swift#L251) | 展开后前四张和后续项目之间只留极细分隔线，两组卡片一起滚动，收起入口保留。 |
| 2. 去浅底 | [首页全部项目](../ThoughtBoard/UI/BoardView.swift#L251) | 后续项目卡片直接铺在画布底色上，实测截图保留卡片原有白底与细描边。 |
| 3. 长按置顶及删除 | [项目卡片菜单](../ThoughtBoard/UI/BoardView.swift#L356) · [删除事务](../ThoughtBoard/Data/BoardRepository.swift#L337) | 折叠及展开状态均可触发，菜单与卡片等宽、48pt 高。验证置顶重开保留及取消置顶。仅有已删除念头的项目仍显示级联删除提醒，取消保留数据。 |
| 4. 滑块不重叠 | [项目列表留白](../ThoughtBoard/UI/BoardView.swift#L251) | 5 个项目放得下时无滑块。24 个项目时自动出现，测试测量滑块触控区在右列卡片边界外，并拖动到首尾。 |
| 5. 拖动及恢复 | [拖放处理](../ThoughtBoard/UI/ProjectDetail.swift#L334) · [排序事务](../ThoughtBoard/Data/BoardRepository.swift#L147) | 模拟器实拖并重启应用，核对顺序持久保存。注入保存失败后原顺序保留并提示。核心测试验证带删除槽位恢复、新增追加、归属变更、旧记录排序和原时间戳保留。 |
| 6. 表单精简 | [项目表单](../ThoughtBoard/UI/BoardSheets.swift#L378) | 新建表单截图确认移除圆形预览和提示，仍可新建。编辑表单继续提供删除项目。 |
| 7. 长按多选 | [正文手势和多选](../ThoughtBoard/UI/ProjectDetail.swift#L334) | 长按第二条即选中，验证圆圈、零选、全选、取消、确认软删除及恢复。右上菜单仅留删除项目。 |
| 8. 三种直接复制 | [复制按钮](../ThoughtBoard/UI/ProjectDetail.swift#L529) · [范围规则](../ThoughtBoard/Data/BoardRepository.swift#L172) | 三个按钮均点按成功并显示计数提示。空稿开键盘仍显示，输入后隐藏，清空后恢复，多选时隐藏。三个范围的内容和已删除标记由核心测试校验。 |
| 9. 固定项目胶囊区 | [项目选择区与换行布局](../ThoughtBoard/UI/BoardSheets.swift#L98) | 收起横滑，展开横向排布并换行。24 个项目滚到最后仍保持区域等高，正文位置不变。较紧凑的键盘态露一行，可用高度增加时露两行。再选已选项目可取消归类，完成时才存储。 |
| 10. 正文高度 | [编辑页写作区](../ThoughtBoard/UI/BoardSheets.swift#L40) | 验证短文一行、长文自动放大编辑面板、输入框内滚动。收起键盘后同一条正文可用高度增大超过 100pt，完成和 72pt 麦克风始终可见。模拟转写及保存后重开也经过测试。 |
