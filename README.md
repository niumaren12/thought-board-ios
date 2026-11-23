# 想法看板

iPhone 原生单机看板。首轮以 iPhone 15 竖屏和 Grok 的 B「温柔小宇宙」交接图验收。构建基线为 Xcode 27.1 / iOS 27.1 SDK 或更新版本，部署目标为 iOS 17。

- SwiftUI 绘制自由画布、项目和编辑界面，布局使用当前容器尺寸与动态安全区。
- SwiftData 保存正文、项目归属和软删除状态。Apple Speech 只使用设备端中文转写。
- 真机使用 Xcode 的 Apple 账户 Personal Team 自动签名。保持同一签名团队与 Bundle ID 做覆盖安装。
- 设计和工程约束见 [本轮计划](docs/iphone15-local-plan.md)。
