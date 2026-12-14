import SwiftUI
import SwiftData

@main
struct ThoughtBoardApp: App {
    @State private var repository: BoardRepository?
    @State private var syncSession: BoardSyncSession?
    @State private var failed = false
    private let quickCapture = QuickCaptureEntry.shared

    init() {
        CosmosType.registerFonts()
        if Self.testDirectory == nil { TodoNotificationRouter.shared.register() }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let repository {
                    BoardView(repository: repository, sync: syncSession, quickCapture: quickCapture)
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
            .onOpenURL { url in
                if let mode = QuickCaptureMode(url: url) { quickCapture.submit(mode) }
            }
            .task {
                if repository == nil && !failed { openStore() }
            }
        }
    }

    /// 自动化验收使用独立数据库和草稿目录，重开时可核对真实保存状态。
    private static var testDirectory: URL? {
        #if DEBUG && targetEnvironment(simulator)
        if let token = ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"],
           let id = UUID(uuidString: token) {
            return URL.temporaryDirectory.appending(path: "ui-test-" + id.uuidString, directoryHint: .isDirectory)
        }
        #endif
        return nil
    }

    /// 旧首页草稿与项目草稿沿用原路径，测试环境使用对应的临时目录。
    static var editorDrafts: LocalEdits {
        LocalEdits(directory: (testDirectory ?? URL.applicationSupportDirectory)
            .appending(path: "VoiceCapture/Edits", directoryHint: .isDirectory))
    }

    static func draftFile(projectID: UUID?) -> VoiceCaptureDraftFile {
        if let directory = testDirectory {
            let name = projectID.map { "VoiceDraft-" + $0.uuidString + ".json" } ?? "VoiceDraft.json"
            return VoiceCaptureDraftFile(url: directory.appending(path: name))
        }
        return VoiceCaptureDraftFile(projectID: projectID)
    }

    /// 存储出错时保留原文件，重试沿用原来的容器位置。
    private func openStore() {
        do {
            let testStoreURL = Self.testDirectory?.appending(path: "Board.sqlite")
            let container = try BoardRepository.makeContainer(storeURL: testStoreURL)
            #if DEBUG && targetEnvironment(simulator)
            // 在隔离样本加载后才注入一次保存失败，供批量事务界面回归。
            var rejectNextSave = false
            let opened = try BoardRepository(container: container) { context in
                if rejectNextSave {
                    rejectNextSave = false
                    throw CocoaError(.fileWriteUnknown)
                }
                try context.save()
            }
            if let sample = ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_SAMPLE"],
               ["1", "locked-review", "single-note", "long-project", "project-list", "editor-layout",
                "home-notes", "home-long", "home-many-projects", "organize", "calendar"].contains(sample), testStoreURL != nil,
               opened.ideas.isEmpty, opened.projects.isEmpty {
                try loadScreenshotSample(into: opened, sample: sample)
                if sample == "organize" {
                    // 仅隔离模拟器补入跨日期样本，正式创建路径始终使用真实时间。
                    let context = ModelContext(container)
                    let notes = ["周末给阳台绿植换盆", "想新项目的名字", "问房东热水器保修期",
                                 "给妈妈挑生日礼物", "重读习惯那一章做笔记", "把旧手机里的照片备份",
                                 "周五和老陈约咖啡", "试试早起半小时"]
                    let now = Date.now
                    for (index, days) in [0, 0, 1, 2, 4, 8, 9, 12].enumerated() {
                        let date = now.addingTimeInterval(-Double(days) * 86400)
                        context.insert(StoredIdea(IdeaRecord(id: UUID(), text: notes[index], originalText: nil,
                            source: .typed, projectID: nil, deletedAt: nil, createdAt: date, updatedAt: date,
                            sortIndex: index - 10)))
                    }
                    try context.save()
                    try opened.reload()
                }
            }
            #else
            let opened = try BoardRepository(container: container)
            #endif
            try opened.restoreUnassignedIdeas()
            #if DEBUG && targetEnvironment(simulator)
            rejectNextSave = testStoreURL != nil
                && ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_BATCH_SAVE_FAILURE"] == "1"
            #endif
            repository = opened
            if Self.testDirectory == nil { syncSession = BoardSyncSession(repository: opened, host: false) }
            failed = false
        } catch {
            failed = true
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// 视觉验收使用独立的示例数据，冷启动时读取上一次写入的同一批记录。
    private func loadScreenshotSample(into store: BoardRepository, sample: String) throws {
        // 用模拟器当天生成日期样本，跨周、跨月运行也不会依赖键盘或系统提醒权限。
        if sample == "calendar" {
            let today = Date.now
            try store.saveFixed(nil, text: "读十页书", start: today, slot: .anytime, settings: FixedSchedule())
            try store.schedule([], plan: .init(day: today, slot: .morning), newText: "量一下书房的窗户")
            try store.schedule([], plan: .init(day: today, slot: .afternoon, repeatDays: 3), newText: "去取样品")
            return
        }
        if sample == "home-many-projects" {
            let colors = ["sage", "taupe", "terracotta", "slate"]
            let names = ["晚间阅读", "手帐素材", "家庭清单", "春日相册", "办公小事", "随手摘录", "花草养护", "厨房灵感",
                         "散步路线", "节日准备", "旧物整理", "周末去处", "近期待办", "想读的书", "给家里的信", "读书笔记",
                         "看展计划", "房间布置", "散步时想到的", "周末采购", "日常", "书房", "旅行准备", "周日计划"]
            for (index, name) in names.enumerated() {
                _ = try store.createProject(name: name, colorToken: colors[index % colors.count])
            }
            _ = try store.createIdea(text: "留在首页的念头。", source: .typed, projectID: nil)
            return
        }
        if sample == "home-long" {
            for index in (1...18).reversed() {
                try store.createIdea(text: String(format: "未归类念头 %02d", index), source: .typed, projectID: nil)
            }
        }
        if sample == "home-notes" {
            for text in ["把窗台留给一小盆薄荷。", "周末去旧书店看看，顺路买一支写起来顺手的笔。",
                         "试试换一条回家的路。\n把路过的小店记下来。", "想起一个还没写完的故事。"].reversed() {
                try store.createIdea(text: text, source: .typed, projectID: nil)
            }
        }
        let study = try store.createProject(name: "书房", colorToken: "terracotta")
        if sample == "single-note" {
            try store.createIdea(text: "留一点空白", source: .typed, projectID: study.id)
            return
        }
        if sample == "editor-layout" {
            for (name, color) in [("周末", "slate"), ("日常", "sage"), ("未分类样例", "taupe"), ("旅行", "clay")] {
                try store.createProject(name: name, colorToken: color)
            }
            let long = (1...45).map { "长文第\($0)行，桌子的位置和尺寸。" }.joined(separator: "\n")
            try store.createIdea(text: long, source: .typed, projectID: study.id)
            try store.createIdea(text: "量一下书桌尺寸。", source: .typed, projectID: study.id)
            return
        }
        if sample == "long-project" {
            for index in (1...18).reversed() {
                try store.createIdea(text: String(format: "位置测试 %02d", index), source: .typed, projectID: study.id)
            }
            return
        }
        let forLockedReview = ["locked-review", "project-list", "home-notes", "home-long"].contains(sample)
        let weekend = try store.createProject(name: "周末", colorToken: forLockedReview ? "slate" : "sand")
        let studyNotes = forLockedReview
            ? ["想要一盏暖一点的落地灯。", "比较几家装修报价。", "量一下书桌尺寸，\n看看窗边能不能放下小书架。"]
            : ["量一下书桌尺寸", "比较几家装修报价", "想要一盏暖一点的落地灯"]
        for text in studyNotes.reversed() {
            try store.createIdea(text: text, source: .typed, projectID: study.id)
        }
        try store.createIdea(text: "去看展", source: .typed, projectID: weekend.id)
        if forLockedReview {
            let everyday = try store.createProject(name: "日常", colorToken: "clay")
            try store.createIdea(text: "给家里买束花", source: .typed, projectID: everyday.id)
            let deleted = try store.createIdea(text: "周末去看看木色的置物架。", source: .typed, projectID: study.id)
            try store.softDeleteIdea(deleted.id)
        }
        if ["project-list", "home-notes", "home-long"].contains(sample) {
            let deletedOnly = try store.createProject(name: "旅行准备", colorToken: "sage")
            let removed = try store.createIdea(text: "只保留在已删除中的路线。", source: .typed, projectID: deletedOnly.id)
            try store.softDeleteIdea(removed.id)
            try store.createProject(name: "周日计划", colorToken: "taupe")
        }
    }
    #endif
}

#if DEBUG && targetEnvironment(simulator)
/// 用确定的回调走完真实按压与松手界面，无需在模拟器读取麦克风。
@MainActor
final class UITestSpeechCapture: SpeechCaptureService {
    private(set) var needsPermission: Bool
    private let unavailable: Bool
    private var receive: (@MainActor @Sendable (SpeechCaptureEvent) -> Void)?
    private var samples: Task<Void, Never>?
    private var ending: Task<Void, Never>?

    init(needsPermission: Bool = false, unavailable: Bool = false) {
        self.needsPermission = needsPermission
        self.unavailable = unavailable
    }

    func requestAccess() async -> SpeechCaptureAccess {
        needsPermission = false
        return .granted
    }

    func start(autoStopAfter _: TimeInterval?, isQuickCapture _: Bool,
               receive: @escaping @MainActor @Sendable (SpeechCaptureEvent) -> Void) throws {
        if unavailable { throw SpeechCaptureError.unavailable }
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

    func finishInput(automaticStop _: Bool) {
        samples?.cancel()
        ending = Task {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            receive?(.finished)
        }
    }

    func cancel() {
        samples?.cancel()
        samples = nil
        ending?.cancel()
        ending = nil
        receive = nil
    }
}
#endif
