import SwiftUI
import SwiftData

struct BoardView: View {
    let repository: BoardRepository

    @AppStorage("driftEnabled") private var driftEnabled = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorSchemeContrast) private var contrast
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
    @State private var homeInputExpanded = false
    @State private var canvasDensity: CanvasDensity = .sparse
    @State private var headerHeight: CGFloat = 0
    @State private var menuHeight: CGFloat = 0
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
                            onNotice: { show($0) }, notice: notice, voice: voiceFor(id)
                        )
                    } else {
                        ContentUnavailableView("找不到这个项目", systemImage: "tray")
                    }
                }
        }
        .modifier(VoiceCaptureLifecycle(capture: voice))
        .onChange(of: path, initial: true) { _, _ in restoreVoice(in: path.last) }
        .onChange(of: route?.id) { _, value in
            if value != nil { voice?.interrupted() }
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
        ZStack(alignment: .top) {
            // 键盘与长文输入遮住原画布，画布的容器几何保持原位。
            VStack(spacing: 0) {
                Color.clear.frame(height: menuHeight)
                CanvasBoard(nodes: nodes, seed: seed,
                            suspended: scenePhase != .active || homeFocused || route != nil
                                || voice?.isCapturing == true || !path.isEmpty || notice != nil
                                || deleting != nil || showingExporter,
                            driftEnabled: driftEnabled, onOpen: { node in
                    if node.isProject { path.append(node.id) } else { route = .idea(node.id) }
                }, onChooseProject: { route = .idea($0.id) }, onDrop: assign,
                            headerInset: max(0, headerHeight - menuHeight),
                            viewportObscured: homeFocused || homeInputExpanded || headerHeight <= menuHeight,
                            onDensityChange: { canvasDensity = $0 })
                Color.clear.frame(height: 70)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .opacity(homeInputExpanded ? 0 : 1)
            .allowsHitTesting(!homeInputExpanded)
            .accessibilityHidden(homeInputExpanded)

            VStack(spacing: 0) {
                HStack {
                    RoundControl(icon: "line.3.horizontal", label: "打开菜单") { route = .menu }
                        .accessibilityIdentifier("home-menu")
                    Spacer()
                    Text("选择")
                        .font(CosmosType.font(16))
                        .tracking(0.5)
                        .foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary)
                        .frame(minWidth: 71, minHeight: 44)
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }

                TimelineView(.periodic(from: Date(), by: 60)) { context in
                    Text(greeting(for: context.date))
                        .font(CosmosType.font(29))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(canvasDensity == .packed
                            ? (contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary) : Cosmos.ink)
                        .padding(.horizontal, 22)
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                }
                .opacity(homeInputExpanded ? 0 : 1)
                .accessibilityHidden(homeInputExpanded)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }

            GeometryReader { geometry in
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let notice, !homeInputExpanded {
                        QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
                    }
                    InputDock(placeholder: "写下一个念头…", text: $homeDraft, onFocus: { homeFocused = $0 },
                              onSend: { saveText(in: nil) }, onSpeak: { handleVoicePress($0, projectID: nil) },
                              maximumHeight: max(58, geometry.size.height - menuHeight - 8),
                              onExpanded: { homeInputExpanded = $0 }, voice: voiceFor(nil))
                }
            }
        }
        .background(Cosmos.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// 恢复当前页面所属的草稿。切换项目或返回首页会立即停止旧页面收音。
    private func restoreVoice(in projectID: UUID?) {
        if let voice, voice.draft.projectID == projectID { return }
        voice?.leave()
        var service: any SpeechCaptureService = OnDeviceSpeechCapture()
        var draftFile = VoiceCaptureDraftFile(projectID: projectID)
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if let token = environment["THOUGHT_BOARD_UI_TEST_STORE"], let id = UUID(uuidString: token) {
            if environment["THOUGHT_BOARD_UI_TEST_VOICE"] == "1" { service = UITestSpeechCapture() }
            let draftName = projectID.map { "VoiceDraft-" + $0.uuidString + ".json" } ?? "VoiceDraft.json"
            draftFile = VoiceCaptureDraftFile(url: URL.temporaryDirectory
                .appending(path: "ui-test-" + id.uuidString, directoryHint: .isDirectory)
                .appending(path: draftName))
        } else {
            try? VoiceCaptureDraftFile.migrateLegacyProjectDraft()
        }
        #else
        try? VoiceCaptureDraftFile.migrateLegacyProjectDraft()
        #endif
        let capture = VoiceCaptureState(projectID: projectID, service: service, file: draftFile,
                                        isAlreadySaved: { id in repository.ideas.contains { $0.id == id } },
                                        write: { text, id, target in
            try repository.createIdea(text: text, source: .speech, projectID: target, id: id)
        })
        if scenePhase != .active { capture.sceneInactive(background: scenePhase == .background) }
        capture.open()
        voice = capture
    }

    /// 只把转写和恢复的草稿显示在其最初归属的输入栏。
    private func voiceFor(_ projectID: UUID?) -> VoiceCaptureState? {
        guard let voice, voice.draft.projectID == projectID else { return nil }
        return voice
    }

    /// 触摸和辅助功能操作都由当前归属的同一状态机收尾。
    private func handleVoicePress(_ event: VoicePressEvent, projectID: UUID?) {
        if case .began = event { restoreVoice(in: projectID) }
        if case .accessibilityActivate = event { restoreVoice(in: projectID) }
        voiceFor(projectID)?.press(event)
    }

    @ViewBuilder
    private func sheet(_ value: BoardRoute) -> some View {
        switch value {
        case .menu:
            LocalMenuSheet(repository: repository, driftEnabled: $driftEnabled) { action in
                switch action {
                case .close: route = nil
                case .openProject(let id): pendingProject = id; route = nil
                case .openIdea(let id): pendingRoute = .idea(id); route = nil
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
                             existingNames: repository.projects.filter { $0.id != id }.map(\.name),
                             deletedCount: id.map { repository.deletedIdeas(in: $0).count } ?? 0) { name, color in
                if let id { try repository.updateProject(id, name: name, colorToken: color) }
                else { try repository.createProject(name: name, colorToken: color) }
                route = nil
            } onClose: { route = nil } onDelete: {
                guard let id else { return }
                try repository.deleteProjectKeepingIdeas(id)
                route = nil
                if path.last == id { path.removeLast() }
            }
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
        if canvasDensity == .crowded { return "这儿有点挤了。\n先给几个念头找个项目吧。" }
        if canvasDensity == .packed { return "已经帮你挤了挤。" }
        return switch Calendar.current.component(.hour, from: date) {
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
