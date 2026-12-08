# P3 系统语音快记扩展接入

在独立 P3 工作树操作。快记扩展的 iPhone 部署目标为 iOS 17。锁屏小组件支持圆形和矩形，控制中心控件只在 iOS 18 及以上注册。

## 工程配置

P3 已在 Xcode 创建 `ThoughtBoardWidgetsExtension`，由 `ThoughtBoard` 仅在 iOS 中嵌入。打开该工程后可直接构建现有的 `ThoughtBoard` scheme。保留以下步骤供源码版重建或核对已有配置。

### 添加或核对 Target

1. 打开 `ThoughtBoard.xcodeproj`。选 **File → New → Target… → iOS → Widget Extension → Next**。把 **Product Name** 设为 `ThoughtBoardWidgets`，**Embed in Application** 选 `ThoughtBoard`。Live Activity、Configuration App Intent 和 Control 留空。点 **Finish**。如果提示切换 scheme，选 **Don’t Activate**。
2. 点左侧蓝色项目图标，再到 **TARGETS → ThoughtBoardWidgetsExtension → General → Minimum Deployments**，将 iOS 设为 **17.0**。若 General 中没显示该项，在 **Build Settings** 搜索 `iOS Deployment Target`，为 Debug 和 Release 都设为 17.0。主 App 沿用现有 iOS 17.0 配置。
3. 在两个目标的 **Signing & Capabilities** 开启 **Automatically manage signing**，选择原开发团队。主 App 的 iOS Bundle ID 为 `app.local.c53a19.thoughtboard`，扩展为 `app.local.c53a19.thoughtboard.widgets`。主 App 的 macOS 标识和签名设置沿用原配置。
4. 在主 App 的 iOS **Signing & Capabilities → + Capability → App Groups** 勾选 `group.app.local.c53a19.thoughtboard`。如列表中没有这个组，在 **App Groups** 行下点 **+** 注册这个固定标识。扩展仅转到前台语音入口，无共享库权限要求。免费 Personal Team 下，扩展自己的 App ID 和开发描述文件也各受 7 天有效期限制。若 Xcode 报 App ID 额度不足，保存原报错，暂停签名，保持上面约定的 Bundle ID。
5. 添加 `ThoughtBoardWidgets/QuickCaptureWidgetBundle.swift` 到扩展 Target。Xcode 若因使用同步文件夹而自动纳入该文件，核对 Target Membership 即可。模板生成的代码退出扩展的 Target Membership，扩展只留一个 `@main` 入口。保留 Xcode 为扩展生成的 Info.plist 设置。
6. 选 `ThoughtBoard/Intents/VoiceCaptureControlIntent.swift`，在右侧 **File Inspector → Target Membership** 同时勾选 `ThoughtBoard` 和 `ThoughtBoardWidgetsExtension`。`VoiceCaptureControlIntent+App.swift` 及原来的 `CaptureThoughtIntent.swift` 只在主 App Target。
7. 进入 `ThoughtBoard` 的 **Build Phases**，展开 **Embed Foundation Extensions**（或名称为 **Embed App Extensions** 的 Copy Files 阶段）。核对 `ThoughtBoardWidgetsExtension.appex`，在可见的 Filters 控件里仅选 iOS，并检查依赖只在 iOS 构建时生效。用 `ThoughtBoard` scheme 依次选择 iPhone 模拟器与 My Mac，按 `⌘B`。核对 iPhone 构建里有扩展，Mac 可独立构建。

参考 [Apple 创建 Widget Extension](https://developer.apple.com/documentation/widgetkit/creating-a-widget-extension)、[控制中心打开 App](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)、[配置 App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) 和 [配置构建阶段](https://developer.apple.com/documentation/xcode/customizing-the-build-phases-of-a-target)。

免费团队的期限见 [Apple 开发者账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)。

## 验收

- 用 iOS 17 环境构建并核对锁屏组件。控制中心控件仅在 iOS 18 及以上可用。
- 在支持签名的 iPhone 上，长按锁屏编辑 → 自定 → 锁定屏幕 → 添加小组件，在小念头下分别选择圆形或矩形。确认两者为系统单色样式，圆形只显示麦克风，矩形显示麦克风与「语音快记」。点按时先完成手机解锁，App 进入前台后显示「正在听」。首次使用先在小念头里授权。
- 打开控制中心，点 **+ → 添加控件 → 小念头 → 语音快记**。测试已解锁和已锁定时的前台打开行为。用 VoiceOver 确认两个锁屏组件和控制中心按钮均读出「语音快记」。
- 在支持操作按钮的 iPhone 上，通过「设置 → 操作按钮 → 快捷指令」选择「语音记一个念头」。点系统入口后核对实时转写、结束和取消。普通启动依然安静。
- 真机签名覆盖前先获准，备份旧库、WAL 和草稿并保留原签名回滚包。已确认的验收真机是 iPhone 15 Pro Max（iOS 27.2.1）。
