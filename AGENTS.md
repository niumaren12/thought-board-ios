# Repository Guidelines

Project requirements and acceptance records live in `~/Documents/Knowledge/01-Projects/小念头/需求与验收记录.md`. Repository-specific implementation notes live in `docs/`.

## Project Structure and Swift Style

`ThoughtBoard/UI/` contains the iPhone SwiftUI screens, `Mac/` contains the native Mac window, and `Platform/` contains the shared sync settings. `Data/` owns SwiftData records, repository operations, and LAN sync, while `Capture/` owns speech and drafts. Use four-space indentation, `UpperCamelCase` for types, and `lowerCamelCase` for members. Reuse the app’s existing styles and repository methods.

## Build, Run, and Test

Use Xcode 27.1 or later. Open `ThoughtBoard.xcodeproj`, select the `ThoughtBoard` scheme and either My Mac (macOS 14+) or an iPhone simulator (iOS 17+), then press `⌘R`.

- `swift test` runs the XCTest core suite in `ThoughtBoardTests/`.
- `THOUGHT_BOARD_TEST_LAN=1 swift test` includes the Bonjour/TLS round trip and needs local network access. Tests use isolated stores.
- `xcrun simctl list devices available` lists simulator IDs.
- `xcodebuild -project ThoughtBoard.xcodeproj -scheme ThoughtBoard -destination 'id=<SIMULATOR_UDID>' CODE_SIGNING_ALLOWED=NO test` runs the UI suite in `ThoughtBoardUITests/`. Replace the placeholder with an available simulator ID.

Name XCTest methods `test<Behavior>`. Use isolated sample stores for UI tests. For persistence changes, check reopening and save-failure rollback. For gesture changes, exercise the actual gesture and neighboring interactions that could conflict.

For sync changes, check first import, retries after reopening, concurrent edits, and delete-versus-edit. Keep drafts and pairing secrets outside the sync payload. Never replace a live database with files received from the other device.

For iOS store changes, verify WAL migration, original-file retention, fallback before migration, and reload across two containers. Register the App Group in Xcode for the existing iOS team and keep the Mac store path and iPhone draft path independent.

For iPhone quick capture, verify ordinary launches stay silent, the keyboard and voice links stay separate, and cancel and interruption preserve the intended draft. Check microphone haptics, real Chinese recognition, and Siri on a physical device.

## 用户强调与禁区

Get approval for a visual preview before implementing appearance changes. Keep speech capture draft-only until explicit send. Preserve existing data and soft-delete behavior when editing or restoring records. Before an approved phone update, back up the database and drafts and retain the signed rollback build.

## Commits and Review

Recent commits use concise Chinese summaries, for example `按走查反馈微调念头预览与项目卡片排版`. Keep commits focused. In pull requests, explain the change, link relevant issues, and record the tests run. Attach simulator screenshots or recordings for UI changes and identify any checks that still require a physical device.
