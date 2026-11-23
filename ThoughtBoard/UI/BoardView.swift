import SwiftUI
import SwiftData

struct BoardView: View {
    let repository: BoardRepository

    @AppStorage("driftEnabled") private var driftEnabled = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [UUID] = []
    @State private var route: BoardRoute?
    @State private var pendingRoute: BoardRoute?
    @State private var pendingProject: UUID?
    @State private var voice: VoiceCaptureState?
    // 视图重建时沿用进程种子，只有冷启动或主动散落才换布局。
    private static let launchSeed = UInt64.random(in: 1...UInt64.max)
    @State private var seed = BoardView.launchSeed
    @State private var homeDraft = ""
    @State private var projectDrafts: [UUID: String] = [:]
    @State private var homeFocused = false
    @State private var notice: Notice?
    @State private var queuedNotices: [Notice] = []
    @State private var deleting: IdeaRecord?
    @State private var exportDocument: BoardExportDocument?
    @State private var showingExporter = false

    private var nodes: [CanvasNode] {
        let counts = Dictionary(grouping: repository.ideas.filter { $0.projectID != nil && $0.deletedAt == nil },
                                by: \.projectID)
        return repository.unassigned.map { CanvasNode(id: $0.id, text: $0.text) }
            + repository.projects.map {
                CanvasNode(id: $0.id, text: $0.name, color: $0.colorToken, count: counts[$0.id]?.count ?? 0)
            }
    }

    var body: some View {
        NavigationStack(path: $path) {
            home
                .navigationDestination(for: UUID.self) { id in
                    if let project = repository.projects.first(where: { $0.id == id }) {
                        ProjectDetail(
                            project: project, repository: repository, draft: draft(for: id),
                            onWrite: { saveText(in: id) }, onSpeak: { handleVoicePress($0, projectID: id) },
                            onEditIdea: { route = .idea($0) }, onEditProject: { route = .project(id) },
                            onMoveToCanvas: moveToCanvas,
                            onNotice: { show($0) }, onRemoved: { path.removeLast() }, notice: notice
                        )
                    } else {
                        ContentUnavailableView("找不到这个项目", systemImage: "tray")
                    }
                }
        }
        .accessibilityHidden(voice != nil)
        .overlay {
            if let voice {
                VoiceCaptureView(capture: voice, onSave: { text, id, projectID in
                    let existingTarget = repository.projects.contains { $0.id == projectID } ? projectID : nil
                    try repository.createIdea(text: text, source: .speech, projectID: existingTarget, id: id)
                }, onClose: { self.voice = nil })
            }
        }
        .tint(Cosmos.accent)
        .sheet(item: $route, onDismiss: resumePresentation, content: sheet)
        .alert("删除这个念头？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { item in
            Button("删除", role: .destructive) { removeUnassigned(item) }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("删除后有 5 秒可以撤销。") }
        .fileExporter(isPresented: $showingExporter, document: exportDocument,
                      contentType: .json, defaultFilename: exportName) { result in
            switch result {
            case .success: show("已导出到所选位置")
            case .failure(let error):
                let nsError = error as NSError
                if nsError.domain != NSCocoaErrorDomain || nsError.code != NSUserCancelledError {
                    show("没能导出，请再试一次。")
                }
            }
            exportDocument = nil
        }
        .task(id: notice?.id) {
            guard let id = notice?.id else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, notice?.id == id else { return }
            advanceNotice()
        }
    }

    private var home: some View {
        VStack(spacing: 0) {
            HStack {
                RoundControl(icon: "line.3.horizontal", label: "打开菜单") { route = .menu }
                    .accessibilityIdentifier("home-menu")
                Spacer()
                Menu {
                    Button("新建项目", systemImage: "plus") { route = .project(nil) }
                    Button("重新散落", systemImage: "shuffle") { seed = UInt64.random(in: 1...UInt64.max) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17))
                        .foregroundStyle(Cosmos.ink)
                        .frame(width: 40, height: 40)
                        .background(Cosmos.surface, in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }.accessibilityLabel("更多")
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)

            TimelineView(.periodic(from: Date(), by: 60)) { context in
                Text(greeting(for: context.date))
                    .font(CosmosType.font(19))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Cosmos.ink)
                    .padding(.horizontal, 22)
                    .padding(.top, 19)
                    .padding(.bottom, 10)
            }

            CanvasBoard(nodes: nodes, seed: seed,
                        suspended: scenePhase != .active || homeFocused || route != nil || voice != nil
                            || !path.isEmpty || notice != nil || deleting != nil || showingExporter,
                        driftEnabled: driftEnabled, onOpen: { node in
                if node.isProject { path.append(node.id) } else { route = .idea(node.id) }
            }, onChooseProject: { route = .idea($0.id) }, onDrop: assign)

            if let notice { QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action) }

            InputDock(placeholder: "写下一个念头…", text: $homeDraft, onFocus: { homeFocused = $0 },
                      onSend: { saveText(in: nil) }, onSpeak: { handleVoicePress($0, projectID: nil) })
        }
        .background(Cosmos.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// 用同一窗口的覆盖层承接转写，让原麦克风留在触摸链上直到松手。
    private func handleVoicePress(_ event: VoicePressEvent, projectID: UUID?) {
        if let voice {
            voice.press(event)
            return
        }
        guard scenePhase == .active else { return }
        switch event {
        case .began, .accessibilityActivate:
            var service: any SpeechCaptureService = OnDeviceSpeechCapture()
            var draftFile = VoiceCaptureDraftFile()
            #if DEBUG && targetEnvironment(simulator)
            let environment = ProcessInfo.processInfo.environment
            if environment["THOUGHT_BOARD_UI_TEST_VOICE"] == "1",
               let token = environment["THOUGHT_BOARD_UI_TEST_STORE"], let id = UUID(uuidString: token) {
                service = UITestSpeechCapture()
                draftFile = VoiceCaptureDraftFile(url: URL.temporaryDirectory
                    .appending(path: "ui-test-" + id.uuidString, directoryHint: .isDirectory)
                    .appending(path: "VoiceDraft.json"))
            }
            #endif
            let capture = VoiceCaptureState(projectID: projectID, service: service, file: draftFile) { id in
                repository.ideas.contains { $0.id == id }
            }
            capture.open()
            voice = capture
            capture.press(event)
        case .ended, .cancelled:
            break
        }
    }

    @ViewBuilder
    private func sheet(_ value: BoardRoute) -> some View {
        switch value {
        case .menu:
            LocalMenuSheet(repository: repository, driftEnabled: $driftEnabled) { action in
                switch action {
                case .close: route = nil
                case .openProject(let id): pendingProject = id; route = nil
                case .newProject: pendingRoute = .project(nil); route = nil
                case .about: pendingRoute = .about; route = nil
                case .export: pendingRoute = .export; route = nil
                }
            }
        case .idea(let id):
            if let idea = repository.ideas.first(where: { $0.id == id && $0.deletedAt == nil }) {
                IdeaEditSheet(idea: idea, projects: repository.projects) { text, projectID in
                    try repository.updateIdea(id, text: text, projectID: projectID)
                    route = nil
                } onDelete: {
                    if idea.projectID != nil {
                        try repository.softDeleteIdea(id)
                        route = nil
                        show("已移到列表末尾，可恢复")
                    } else {
                        pendingRoute = .delete(idea)
                        route = nil
                    }
                } onClose: { route = nil }
            }
        case .project(let id):
            let project = repository.projects.first(where: { $0.id == id })
            ProjectEditSheet(project: project, count: id.map { repository.activeIdeas(in: $0).count } ?? 0,
                             existingNames: repository.projects.filter { $0.id != id }.map(\.name)) { name, color in
                if let id { try repository.updateProject(id, name: name, colorToken: color) }
                else { try repository.createProject(name: name, colorToken: color) }
                route = nil
            } onClose: { route = nil }
        case .about:
            AboutSheet { route = nil }
        case .export, .delete:
            EmptyView()
        }
    }

    /// 菜单收起后再导航、打开编辑或调用系统文件选择器。
    private func resumePresentation() {
        if let id = pendingProject {
            pendingProject = nil
            path.append(id)
        }
        guard let next = pendingRoute else { return }
        pendingRoute = nil
        switch next {
        case .export:
            do {
                exportDocument = BoardExportDocument(data: try repository.exportData(driftEnabled: driftEnabled))
                showingExporter = true
            } catch { show("没能导出，请再试一次。") }
        case .delete(let item): deleting = item
        default: route = next
        }
    }

    private var exportName: String {
        "小念头-" + Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }

    private func draft(for projectID: UUID?) -> Binding<String> {
        guard let projectID else { return $homeDraft }
        return Binding(get: { projectDrafts[projectID] ?? "" }, set: { projectDrafts[projectID] = $0 })
    }

    private func saveText(in projectID: UUID?) {
        let field = draft(for: projectID)
        let text = field.wrappedValue
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try repository.createIdea(text: text, source: .typed, projectID: projectID)
            field.wrappedValue = ""
        } catch { show("没能保存，文字还在这里。") }
    }

    private func assign(_ id: UUID, to projectID: UUID) -> Bool {
        do { return try repository.assignIdea(id, to: projectID) }
        catch { show("没能保存，念头还在这里。"); return false }
    }

    /// 使用刚保存的快照验证撤销目标，避免覆盖随后发生的编辑。
    private func moveToCanvas(_ item: IdeaRecord) {
        do {
            try repository.moveToCanvas(item.id)
            let moved = repository.ideas.first { $0.id == item.id }
            show("已移回画布", undo: {
                guard let moved, repository.ideas.first(where: { $0.id == item.id }) == moved else { return }
                do { try repository.updateIdea(item.id, text: item.text, projectID: item.projectID) }
                catch { show("没能撤销，念头还在画布上。") }
            })
        } catch { show("没能移回，念头还在这里。") }
    }

    private func removeUnassigned(_ item: IdeaRecord) {
        do {
            let snapshot = try repository.deleteUnassignedIdea(item.id)
            show("已删除念头", undo: {
                do { try repository.undoUnassignedDeletion(snapshot) }
                catch { show("没能恢复，请再试一次。") }
            })
        } catch { show("没能删除，念头还在这里。") }
    }

    private func show(_ message: String, undo: (() -> Void)? = nil) {
        let entry = Notice(text: message, actionLabel: undo == nil ? nil : "撤销", action: undo.map { action in
            { advanceNotice(); action() }
        })
        if notice?.action != nil {
            queuedNotices.append(entry)
        } else {
            notice = entry
        }
    }

    /// 每条可撤销操作独立保留五秒的可见时间。
    private func advanceNotice() {
        notice = queuedNotices.isEmpty ? nil : queuedNotices.removeFirst()
    }

    private func greeting(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: "早安，留住一个念头。"
        case 11..<17: "下午好，慢慢想。"
        case 17..<22: "晚上好，把念头安顿好。"
        default: "晚安，灵感还醒着。"
        }
    }
}

struct Notice {
    let id = UUID()
    let text: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
}

private enum BoardRoute: Identifiable {
    case menu, idea(UUID), project(UUID?), about, export, delete(IdeaRecord)
    var id: String {
        switch self {
        case .menu: "menu"
        case .idea(let id): "idea-\(id)"
        case .project(let id): "project-\(id?.uuidString ?? "new")"
        case .about: "about"
        case .export: "export"
        case .delete(let item): "delete-\(item.id)"
        }
    }
}
