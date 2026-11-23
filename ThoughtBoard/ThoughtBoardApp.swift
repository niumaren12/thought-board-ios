import SwiftUI
import SwiftData

@main
struct ThoughtBoardApp: App {
    @State private var repository: BoardRepository?
    @State private var failed = false

    init() { CosmosType.registerFonts() }

    var body: some Scene {
        WindowGroup {
            Group {
                if let repository {
                    BoardView(repository: repository)
                } else if failed {
                    ContentUnavailableView {
                        Label("没能打开本机数据", systemImage: "tray")
                    } description: {
                        Text("念头文件仍保存在本机。可以重试读取。")
                    } actions: {
                        Button("重试", action: openStore)
                    }
                } else {
                    ProgressView("正在打开…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Cosmos.canvas.ignoresSafeArea())
            .preferredColorScheme(.light)
            .task {
                if repository == nil && !failed { openStore() }
            }
        }
    }

    /// 自动化验收使用独立数据库，也能验证应用重启后的保存状态。
    private var testStoreURL: URL? {
        #if DEBUG
        if let token = ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"],
           let id = UUID(uuidString: token) {
            return URL.temporaryDirectory.appending(path: "ui-test-" + id.uuidString, directoryHint: .isDirectory)
                .appending(path: "Board.sqlite")
        }
        #endif
        return nil
    }

    /// 存储出错时保留原文件，重试沿用原来的容器位置。
    private func openStore() {
        do {
            let container = try BoardRepository.makeContainer(storeURL: testStoreURL)
            repository = try BoardRepository(container: container)
            failed = false
        } catch {
            failed = true
        }
    }
}
