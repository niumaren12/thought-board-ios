# 界面改版 P1b · 首页与语音

首页的「全部」按创建时间由新到旧，排除已删除念头和已删除项目。「未归类」和项目内继续沿用原顺序，日期分组只为连续区段加标题。未归类可拖到标签，点项目进入原详情。项目复制仍调用 activeIdeas(in:)，含删除内容的复制在末尾追加已删除组。

已按确认的例外保留 28 点标签的 #8A8995，其他小字采用深色。横向标签支持大字体滚动，卡片在辅助字号下可显示三行摘要和多行说明。没有底部栏。短句历史只在内存中保存。主题在启动、回前台、系统时间显著变化和整点复核。

语音状态机、存储、30 秒和 50 秒保护未改。录音时仅展示转写、停麦与取消，结束保留草稿。波形为录音状态动画，支持减弱动态效果，不代表实际音量。权限错误仍使用原提示。

## 自审与回归

旧的展开、收起和拖动滚动条改为横向项目标签。home-unassigned-heading 变为按钮，新增 home-all、voice-transcript。首页无字且未聚焦时隐藏发送。原有首页、项目、语音用例已同步覆盖。长列表重试等待键盘出现，屏幕外项目先横滑再验证可点击性。单行、折行、续说均在软键盘实际显示后核对位置，不放宽距离断言。最终麦克风下沿距键盘 45 点，触摸区 56 点。已查看首页、键盘和语音页截图。


## 验证记录

全新检出 `a02d3ba`，交付前逐文件比对，源码与测试一致。核心测试 109/109，包含 Bonjour/TLS。模拟器测试包、Mac Debug、iPhone SDK Release 均在关闭签名的条件下通过。模拟器 App 内已核对 Widget 扩展。Mac 仍有隐私说明为空的构建警告，iPhone Release 的相机、麦克风、语音识别说明均非空。

隔离 iPhone 15，iOS 27.2。完整界面回归 38/43，跳过 0。以下失败导致测试命令返回 65。

- 稳定失败 testChineseCompositionAndEmojiOnProjectDock、testLongDraftFillsWritingAreaAndFollowsNewInput、testUnassignedLongDraftFillsAndScrolls
- 波动失败 testDeltaCopyWithLargeTextAndLongProjectName、testDeltaHomeMenuAndNewProject
- 新失败 无

未验证真机触感、真实中文识别、系统入口冷启动、VoiceOver 朗读、跨时区整夜换日、所有字号与设备组合。未安装到用户设备。
