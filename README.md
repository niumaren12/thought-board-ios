# 小念头

iPhone 原生单机念头记录。首页固定显示排在前四位的项目，未归类念头独立滚动。项目超过四个时可在首页展开全部，底部保留文字和按住说话输入。左侧菜单也可查看全部项目。构建基线为 Xcode 27.1 / iOS 27.1 SDK 或更新版本，部署目标为 iOS 17。

- SwiftUI 绘制首页、项目抽屉和编辑界面，布局使用当前容器尺寸与动态安全区。
- SwiftData 保存正文、项目归属和软删除状态。Apple Speech 只使用设备端中文转写。
- 首页固定项目、展开和置顶见 [首页项目展开](docs/home-fixed-projects-20261128.md)。拖拽归类和编辑页取消归类见 [首页方向 B](docs/home-direction-b-20261128.md)。旧库迁移和上次真机更新见 [未归类首页](docs/unassigned-home-20261128.md)。

## 安装到自己的 iPhone

1. 在 Xcode 的 `Settings → Apple Accounts` 添加 Apple 账户。
2. 连接 iPhone 并解锁。打开 iPhone 的 `设置 → 隐私与安全性 → 开发者模式`，按提示重启并确认。
3. 打开 `ThoughtBoard.xcodeproj`，在 `ThoughtBoard` 的 `Signing & Capabilities` 保持自动签名，选择自己的签名团队。
4. 在 Xcode 顶部选中这台 iPhone，按 `⌘R` 安装并启动。主屏幕的应用名是「小念头」。[Apple 真机安装文档](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

免费 Personal Team 的描述文件签发后七天到期。用同一签名团队和 Bundle ID 再次运行 `⌘R` 覆盖安装。覆盖前保留原 App，可以在 App 内导出一份看板数据备份。[Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account/)
