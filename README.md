# 小念头

iPhone 原生单机看板。首轮以 iPhone 15 竖屏和 Grok 的 B「温柔小宇宙」交接图验收。构建基线为 Xcode 27.1 / iOS 27.1 SDK 或更新版本，部署目标为 iOS 17。

- SwiftUI 绘制自由画布、项目和编辑界面，布局使用当前容器尺寸与动态安全区。
- SwiftData 保存正文、项目归属和软删除状态。Apple Speech 只使用设备端中文转写。
- 设计和工程约束见 [本轮计划](docs/iphone15-local-plan.md)。
- 气泡散落、直接拖动、复制和按住说话见 [小念头更新](docs/little-thought-update.md)。

## 安装到自己的 iPhone

1. 在 Xcode 的 `Settings → Apple Accounts` 添加 Apple 账户。
2. 连接 iPhone 并解锁。打开 iPhone 的 `设置 → 隐私与安全性 → 开发者模式`，按提示重启并确认。
3. 打开 `ThoughtBoard.xcodeproj`，在 `ThoughtBoard` 的 `Signing & Capabilities` 保持自动签名，选择自己的签名团队。
4. 在 Xcode 顶部选中这台 iPhone，按 `⌘R` 安装并启动。主屏幕的应用名是「小念头」。[Apple 真机安装文档](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

免费 Personal Team 的描述文件签发后七天到期。用同一签名团队和 Bundle ID 再次运行 `⌘R` 覆盖安装。覆盖前保留原 App，可以在 App 内导出一份看板数据备份。[Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account/)
