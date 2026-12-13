# 小念头

iPhone 原生单机念头记录。首页「全部」按创建时间倒序，横滑标签可切到「未归类」、进入项目或新建项目。底部保留打字和按住说话输入。右上角「…」可打开项目管理、回收站、Mac 同步和设置。构建基线为 Xcode 27.1 / iOS 27.1 SDK 或更新版本，部署目标为 iOS 17。

- SwiftUI 绘制首页、项目抽屉和编辑界面，布局使用当前容器尺寸与动态安全区。
- SwiftData 保存正文、项目归属和软删除状态。Apple Speech 只使用设备端中文转写。
- 早期的固定项目、展开和置顶方案见 [首页项目展开](docs/home-fixed-projects-20261128.md)。拖拽归类和编辑页取消归类见 [首页方向 B](docs/home-direction-b-20261128.md)。旧库迁移和上次真机更新见 [未归类首页](docs/unassigned-home-20261128.md)。

## 从 iPhone 系统入口语音快记

- 有操作按钮（Action Button）的机型，可在「设置 → 操作按钮 → 快捷指令 → 选取快捷指令」直接绑定「语音记一个念头」。[Apple 操作按钮说明](https://support.apple.com/guide/shortcuts/run-shortcuts-with-the-action-button-apdfea15680b/ios)
- 安装包含快记扩展的构建后，可在 iOS 17 及以上添加锁屏小组件，在 iOS 18 及以上添加控制中心控件。点击入口时，手机需要先解锁，进入小念头后才会开始收音。
- 第一次使用前，在小念头右上角点「… → 设置 → 启用语音快记」，授权麦克风和语音识别。录音结束会留下可编辑草稿，点发送才保存念头。

开发者可按 [Xcode 扩展接入与验收](docs/quick-capture-p3-xcode.md) 配置系统入口。

## 安装到自己的 iPhone

1. 在 Xcode 的 `Settings → Apple Accounts` 添加 Apple 账户。
2. 连接 iPhone 并解锁。打开 iPhone 的 `设置 → 隐私与安全性 → 开发者模式`，按提示重启并确认。
3. 打开 `ThoughtBoard.xcodeproj`，在 `ThoughtBoard` 的 `Signing & Capabilities` 保持自动签名，选择自己的签名团队。
4. 在 Xcode 顶部选中这台 iPhone，按 `⌘R` 安装并启动。主屏幕的应用名是「小念头」。[Apple 真机安装文档](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

免费 Personal Team 的描述文件签发后七天到期。用同一签名团队和 Bundle ID 再次运行 `⌘R` 覆盖安装。覆盖前保留原 App，可以在 App 内导出一份看板数据备份。[Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account/)

**迁移后请勿安装迁移前的构建。** 旧版仍读取旧库，迁移后新增或修改的念头不会显示。确需回退时，先用当前版本的「… → 设置 → 导出数据」保存备份。
