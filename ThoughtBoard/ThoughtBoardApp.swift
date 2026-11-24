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
            let opened = try BoardRepository(container: container)
            #if DEBUG && targetEnvironment(simulator)
            if let sample = ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_SAMPLE"],
               ["1", "locked-review", "sparse-motion", "overflow", "single-note"].contains(sample), testStoreURL != nil,
               opened.ideas.isEmpty, opened.projects.isEmpty {
                try loadScreenshotSample(into: opened, sample: sample)
            }
            #endif
            repository = opened
            failed = false
        } catch {
            failed = true
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// 视觉验收使用独立的示例数据，冷启动时读取上一次写入的同一批记录。
    private func loadScreenshotSample(into store: BoardRepository, sample: String) throws {
        if sample == "single-note" {
            try store.createIdea(text: "留一点空白", source: .typed)
            return
        }
        let study = try store.createProject(name: "书房", colorToken: "terracotta")
        if sample == "sparse-motion" {
            try store.createIdea(text: "留一点空白", source: .typed)
            try store.createIdea(text: "给朋友回一封信", source: .typed)
            return
        }
        if sample == "overflow" {
            for index in 1...52 {
                try store.createIdea(text: String(format: "容量测试 %02d", index), source: .typed)
            }
            return
        }
        let forLockedReview = sample == "locked-review"
        let weekend = try store.createProject(name: "周末", colorToken: forLockedReview ? "softTerracotta" : "sand")
        for text in ["留一点空白", "下楼买一束花", "给朋友回一封信", "找个下午去看海", "记下今天那家好喝的咖啡店"] {
            try store.createIdea(text: text, source: .typed)
        }
        let studyNotes = forLockedReview
            ? ["想要一盏暖一点的落地灯。", "比较几家装修报价。", "量一下书桌尺寸，\n看看窗边能不能放下小书架。"]
            : ["量一下书桌尺寸", "比较几家装修报价", "想要一盏暖一点的落地灯"]
        for text in studyNotes {
            try store.createIdea(text: text, source: .typed, projectID: study.id)
        }
        try store.createIdea(text: "去看展", source: .typed, projectID: weekend.id)
        if forLockedReview {
            let everyday = try store.createProject(name: "日常", colorToken: "clay")
            try store.createIdea(text: "给家里买束花", source: .typed, projectID: everyday.id)
            let deleted = try store.createIdea(text: "周末去看看木色的置物架。", source: .typed, projectID: study.id)
            try store.softDeleteIdea(deleted.id)
        }
    }
    #endif
}

#if DEBUG && targetEnvironment(simulator)
/// 用确定的回调走完真实按压与松手界面，无需在模拟器读取麦克风。
@MainActor
final class UITestSpeechCapture: SpeechCaptureService {
    let needsPermission = false
    private var receive: (@MainActor @Sendable (SpeechCaptureEvent) -> Void)?
    private var samples: Task<Void, Never>?

    func requestAccess() async -> SpeechCaptureAccess { .granted }

    func start(receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) {
        self.receive = receive
        samples = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            receive(.transcript(.init(text: "今天去超市")))
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            receive(.speechPause)
            receive(.transcript(.init(text: "回来买杯咖啡")))
        }
    }

    func finishInput() { receive?(.finished) }

    func cancel() {
        samples?.cancel()
        samples = nil
        receive = nil
    }
}
#endif
