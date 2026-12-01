# Repository Guidelines

Project requirements and acceptance records live in `~/Documents/Knowledge/01-Projects/小念头/需求与验收记录.md`. Repository-specific implementation notes live in `docs/`.

## Project Structure and Swift Style

`ThoughtBoard/UI/` contains SwiftUI screens, `Data/` contains SwiftData records and repository operations, and `Capture/` contains speech capture and draft handling. App assets and fonts live in `ThoughtBoard/Resources/`. Use four-space indentation, `UpperCamelCase` for types, and `lowerCamelCase` for members. Reuse the app’s existing styles and repository methods.

## Build, Run, and Test

Use Xcode 27.1 or later. The deployment target is iOS 17. Open `ThoughtBoard.xcodeproj`, select the `ThoughtBoard` scheme and an iPhone simulator, then press `⌘R` to build and run.

- `swift test` runs the XCTest core suite in `ThoughtBoardTests/`.
- `xcrun simctl list devices available` lists simulator IDs.
- `xcodebuild -project ThoughtBoard.xcodeproj -scheme ThoughtBoard -destination 'id=<SIMULATOR_UDID>' CODE_SIGNING_ALLOWED=NO test` runs the UI suite in `ThoughtBoardUITests/`. Replace the placeholder with an available simulator ID.

Name XCTest methods `test<Behavior>`. Use isolated sample stores for UI tests. For persistence changes, check reopening and save-failure rollback. For gesture changes, exercise the actual gesture and neighboring interactions that could conflict.

## 用户强调与禁区

Get approval for a visual preview before implementing appearance changes. Keep speech capture draft-only until explicit send. Preserve existing data and soft-delete behavior when editing or restoring records. Before an approved phone update, back up the database and drafts and retain the signed rollback build.

## Commits and Review

Recent commits use concise Chinese summaries, for example `按走查反馈微调念头预览与项目卡片排版`. Keep commits focused. In pull requests, explain the change, link relevant issues, and record the tests run. Attach simulator screenshots or recordings for UI changes and identify any checks that still require a physical device.
