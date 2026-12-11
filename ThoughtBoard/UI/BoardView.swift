import SwiftUI
import UIKit
import CoreTransferable

struct BoardView: View {
    let repository: BoardRepository
    var sync: BoardSyncSession? = nil
    let quickCapture: QuickCaptureEntry

    @AppStorage(VoiceCaptureState.QuickCaptureTiming.pauseAutoStopPreferenceKey)
    private var pauseAutoStop = VoiceCaptureState.QuickCaptureTiming.pauseAutoStopDefault
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @State private var path: [BoardDestination] = []
    @State private var route: BoardRoute?
    @State private var editingIdea: IdeaRecord?
    @State private var showsMenu = false
    @State private var menuDeletionError: String?
    @State private var pendingDeletion: ProjectDeletion?
    @State private var homeReveal: ProjectSwipeReveal?
    @State private var homeDragScope = UUID()
    @State private var homeDropProject: UUID?
    @State private var voice: VoiceCaptureState?
    @State private var homeCapture: VoiceCaptureState?
    @State private var homeDockExpanded = false
    @State private var homeInputFocused = false
    @State private var restoreHomeKeyboardAfterSearch = false
    @State private var greetingHeight: CGFloat = 0
    @State private var homeProjectsExpanded = false
    @State private var homeCardMenu: UUID?
    @State private var homeIdeasHeaderHeight: CGFloat = 0
    @State private var lastHomeSave: UUID?
    @State private var lastProjectSave: UUID?
    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 24
    @State private var drafts: [UUID: VoiceCaptureState] = [:]
    @State private var notice: Notice?
    @State private var queuedNotices: [Notice] = []
    @State private var exportDocument: BoardExportDocument?
    @State private var showingExporter = false

    var body: some View {
        NavigationStack(path: $path) {
            home
                .navigationDestination(for: BoardDestination.self) { destination in
                    switch destination {
                    case .trash:
                        ProjectTrash(repository: repository)
                    case .search:
                        IdeaSearchView(repository: repository, onOpenIdea: openIdea)
                    case .project(let id):
                        if let project = repository.projects.first(where: { $0.id == id }) {
                            ProjectDetail(
                                project: project, repository: repository, capture: drafts[id], lastSave: $lastProjectSave,
                                onEditIdea: openIdea, onEditProject: { route = .project(id) },
                                onMoveToUnclassified: moveToUnclassified,
                                onDeleteProject: { pendingDeletion = repository.deletionRequest(for: id) },
                                onNotice: { message, undo in show(message, undo: undo) }, notice: notice
                            )
                        } else {
                            ContentUnavailableView("找不到这个项目", systemImage: "tray")
                        }
                    }
                }
        }
        .modifier(VoiceCaptureLifecycle(capture: voice))
        .task { restoreVoice(in: path.last?.projectID) }
        .onChange(of: quickCapture.pending?.id, initial: true) { _, _ in openQuickCaptureIfReady() }
        .onChange(of: scenePhase) { _, _ in openQuickCaptureIfReady() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { sync?.stopPhoneSync(); return }
            do {
                let knownIDs = Set(repository.ideas.map(\.id))
                try repository.reload()
                // 文字快捷指令写入同一份库，回前台时露出新出现的首页首条。
                if let newest = repository.activeIdeas(in: nil).first, !knownIDs.contains(newest.id) {
                    revealHomeSave(newest.id)
                }
            } catch {
                show(error.localizedDescription)
                return
            }
            guard let sync else { return }
            sync.load()
            while !Task.isCancelled {
                sync.synchronize()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .onChange(of: repository.contentRevision) { _, _ in
            if scenePhase == .active && sync?.hasPendingChanges == true { sync?.synchronize() }
        }
        .onChange(of: path) { _, _ in restoreVoice(in: path.last?.projectID) }
        .onChange(of: route?.id) { _, value in
            if value != nil {
                homeReveal = nil
                voice?.interrupted()
            }
        }
        .tint(Cosmos.accent)
        .projectDeletionAlert($pendingDeletion) { request in
            do { try deleteProject(request) }
            catch {
                if showsMenu { menuDeletionError = error.localizedDescription }
                else { show(error.localizedDescription) }
            }
        }
        .sheet(item: $route, content: sheet)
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

    /// 菜单行始终可用。长稿需要问候行的空间时，由写作区接管。
    private var home: some View {
        VStack(spacing: 0) {
            HStack {
                RoundControl(icon: "line.3.horizontal", label: "打开菜单", action: openMenu)
                    .accessibilityIdentifier("home-menu")
                Spacer()
                RoundControl(icon: "magnifyingglass", label: "搜索念头", action: openSearch)
                    .accessibilityIdentifier("home-search")
                    .disabled(homeCapture?.isCapturing == true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .background { menuSwipeSurface }

            GeometryReader { writingArea in
                VStack(spacing: 0) {
                    if !homeDockExpanded {
                        Text("今天脑子又冒什么泡？")
                            .font(CosmosType.font(25))
                            .foregroundStyle(Cosmos.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                            .padding(.top, 4)
                            .padding(.bottom, 16)
                            .background { menuSwipeSurface }
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("home-greeting")
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { greetingHeight = $0 }
                    }
                    if !homeDockExpanded { homeProjectControls }
                    if homeProjectsExpanded && !homeDockExpanded {
                        homeAllProjects
                    } else {
                        homeList
                            .opacity(homeDockExpanded ? 0 : 1)
                            .allowsHitTesting(!homeDockExpanded)
                            .accessibilityHidden(homeDockExpanded)
                    }
                    if let notice, !homeDockExpanded {
                        QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
                    }
                    if let homeCapture {
                        InputDock(placeholder: "写下一个念头…", capture: homeCapture, onFocus: { focused in
                            homeInputFocused = focused
                            if focused { homeReveal = nil }
                        }, maximumHeight: writingArea.size.height - 8,
                        upperContentHeight: greetingHeight + 44
                            + (homeProjectsExpanded ? 0 : homeIdeasHeaderHeight) + (notice == nil ? 0 : 52),
                        onExpanded: { homeDockExpanded = $0 }, microphoneSize: 58, horizontalInset: 20)
                    }
                }
            }
        }
        .overlay(alignment: .leading) { menuSwipeSurface.frame(width: 20).accessibilityHidden(true) }
        .background(Cosmos.canvas.ignoresSafeArea())
        .overlayPreferenceValue(HomeCardMenuAnchor.self) { anchors in
            if let id = homeCardMenu, let anchor = anchors[id],
               let project = repository.projects.first(where: { $0.id == id }) {
                GeometryReader { geometry in
                    homeCardActions(project, card: geometry[anchor], viewport: geometry.size)
                }
            }
        }
        .allowsHitTesting(!showsMenu)
        .accessibilityHidden(showsMenu)
        .overlay { if showsMenu { menuDrawer } }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard path.isEmpty, restoreHomeKeyboardAfterSearch else { return }
            restoreHomeKeyboardAfterSearch = false
            homeCapture?.requestKeyboard()
        }
        .onChange(of: repository.projects.count) { _, count in
            if count <= 4 { homeProjectsExpanded = false }
        }
    }

    /// 折叠时仅滚动念头；展开期间发送的念头会在收起后定位。
    private var homeList: some View {
        let ideas = repository.activeIdeas(in: nil)
        let column = numberWidth * max(1, CGFloat(String(ideas.count).count) / 2)
        return VStack(alignment: .leading, spacing: 0) {
            if !homeDockExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    homeProjectGrid(repository.projects.prefix(4))
                    Text("未归类")
                        .font(CosmosType.font(12))
                        .foregroundStyle(Cosmos.secondary)
                        .padding(.top, 18)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("home-unassigned-heading")
                }
                .padding(.horizontal, 20)
                .background { menuSwipeSurface }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { homeIdeasHeaderHeight = $0 }
            }
            GeometryReader { viewport in
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(ideas.enumerated()), id: \.element.id) { index, idea in
                                ideaCard(idea, number: String(format: "%02d", index + 1), column: column)
                                    .id(idea.id)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                        .frame(minHeight: viewport.size.height, alignment: .top)
                        .background { menuSwipeSurface }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("home-ideas")
                    .onChange(of: homeDockExpanded || homeProjectsExpanded ? nil : lastHomeSave,
                              initial: true) { _, id in
                        guard let id else { return }
                        scroll.scrollTo(id, anchor: .top)
                        lastHomeSave = nil
                    }
                }
            }
        }
    }

    /// 两个入口共用一行，左侧的数字只计折叠时隐藏的项目。
    private var homeProjectControls: some View {
        let hiddenCount = max(0, repository.projects.count - 4)
        return HStack(spacing: 0) {
            if hiddenCount > 0 {
                Button {
                    homeReveal = nil
                    homeProjectsExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: homeProjectsExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Cosmos.accent)
                            .accessibilityHidden(true)
                        Text(homeProjectsExpanded ? "收起" : "展开全部")
                            .font(CosmosType.font(13))
                            .foregroundStyle(Cosmos.accent)
                        if !homeProjectsExpanded {
                            Text("折叠 \(hiddenCount) 个")
                                .font(CosmosType.font(12))
                                .foregroundStyle(Cosmos.secondary)
                        }
                    }
                    .lineLimit(1)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(homeProjectsExpanded ? "收起" : "展开全部，折叠 \(hiddenCount) 个")
                .accessibilityIdentifier("home-toggle-projects")
            }
            Spacer(minLength: 12)
            Button { route = .project(nil) } label: {
                Text("新建")
                    .font(CosmosType.font(13))
                    .foregroundStyle(Cosmos.accent)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-new-project")
        }
        .padding(.horizontal, 20)
        .background { menuSwipeSurface }
    }

    /// 极细分隔线随项目区滚动，滑块的触控宽度独立留在网格外。
    private var homeAllProjects: some View {
        let projects = repository.projects
        return HomeProjectScroll {
            VStack(alignment: .leading, spacing: 14) {
                homeProjectGrid(projects.prefix(4))
                Rectangle().fill(Cosmos.line).frame(height: 1 / displayScale)
                    .accessibilityHidden(true)
                homeProjectGrid(projects.dropFirst(4))
            }
            .padding(.leading, 20)
            .padding(.trailing, 24)
            .padding(.bottom, 12)
        }
    }

    /// 折叠与展开共用项目卡片和有效念头计数。
    private func homeProjectGrid(_ projects: ArraySlice<ProjectRecord>) -> some View {
        let counts = Dictionary(grouping: repository.ideas.filter { $0.deletedAt == nil }, by: \.projectID)
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(projects) { project in
                homeProjectCard(project, count: counts[project.id]?.count ?? 0)
            }
        }
    }

    /// 轻描边只在悬停时出现，松手后由共用归类入口保存。
    private func homeProjectCard(_ project: ProjectRecord, count: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17)
        let targeted = homeDropProject == project.id
        let open = {
            homeReveal = nil
            path.append(.project(project.id))
        }
        return Group {
            HStack(spacing: 8) {
                Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 14, height: 14)
                Text(project.name)
                    .font(CosmosType.font(15, medium: true))
                    .foregroundStyle(Cosmos.ink)
                    .lineLimit(1)
                if project.pinnedAt != nil {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Cosmos.secondary)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 2)
                Text(count.formatted())
                    .font(CosmosType.font(13)).monospacedDigit()
                    .foregroundStyle(Cosmos.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .background(Cosmos.surface, in: shape)
            .overlay {
                shape.strokeBorder(targeted ? Cosmos.accent.opacity(0.75) : Cosmos.color(0xEAE2D8),
                                   lineWidth: targeted ? 1.5 : 1 / displayScale)
            }
            .contentShape(shape)
        }
        .gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { action in
            switch action {
            case .first:
                homeReveal = nil
                homeCardMenu = project.id
            case .second:
                open()
            }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home-project-card")
        .accessibilityLabel(project.name)
        .accessibilityValue("\(count) 个念头")
        .accessibilityHint(project.pinnedAt == nil ? "" : "已置顶")
        .accessibilityAction(.default) { open() }
        .accessibilityAction(named: project.pinnedAt == nil ? "置顶" : "取消置顶") {
            toggleProjectPin(project)
        }
        .accessibilityAction(named: "删除") {
            pendingDeletion = repository.deletionRequest(for: project.id)
        }
        .anchorPreference(key: HomeCardMenuAnchor.self, value: .bounds) {
            [project.id: $0]
        }
        .dropDestination(for: HomeIdeaDrag.self) { items, _ in
            guard items.count == 1, let item = items.first, item.scope == homeDragScope else { return false }
            homeDropProject = nil
            do {
                let undo = try repository.classifyUnassignedIdea(item.id, into: project.id)
                homeReveal = nil
                show("已归类到\(project.name)", undo: {
                    do {
                        if try !repository.undoIdeaClassification(undo) {
                            show("念头或项目已变化，无法撤销归类。")
                        }
                    } catch { show("没能撤销归类，请再试一次。") }
                })
                return true
            } catch {
                show(error.localizedDescription)
                return false
            }
        } isTargeted: { entered in
            if entered { homeDropProject = project.id }
            else if homeDropProject == project.id { homeDropProject = nil }
        }
    }

    /// 动作横向并排，菜单外框与触发卡片等宽且不超过其高度。
    private func homeCardActions(_ project: ProjectRecord, card: CGRect, viewport: CGSize) -> some View {
        let height: CGFloat = 48
        let below = card.maxY + 5
        let origin = below + height <= viewport.height ? below : max(0, card.minY - height - 5)
        return ZStack(alignment: .topLeading) {
            Path { dimmer in
                dimmer.addRect(CGRect(origin: .zero, size: viewport))
                dimmer.addRoundedRect(in: card, cornerSize: CGSize(width: 17, height: 17))
            }
                .fill(Color.black.opacity(0.16), style: FillStyle(eoFill: true))
                .contentShape(Rectangle())
                .onTapGesture { homeCardMenu = nil }
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                Button {
                    homeCardMenu = nil
                    toggleProjectPin(project)
                } label: {
                    homeCardActionLabel(project.pinnedAt == nil ? "置顶" : "取消置顶", color: Cosmos.ink)
                }
                .accessibilityIdentifier("home-project-pin")
                Rectangle().fill(Cosmos.line).frame(width: 1 / displayScale, height: 28)
                    .accessibilityHidden(true)
                Button(role: .destructive) {
                    homeCardMenu = nil
                    pendingDeletion = repository.deletionRequest(for: project.id)
                } label: {
                    homeCardActionLabel("删除", color: Cosmos.danger)
                }
                .accessibilityIdentifier("home-project-delete")
            }
            .buttonStyle(.plain)
            .frame(width: card.width, height: height)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Cosmos.line).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home-project-card-actions")
            .accessibilityAction(.escape) { homeCardMenu = nil }
            .offset(x: card.minX, y: origin)
        }
        .accessibilityAddTraits(.isModal)
    }

    private func homeCardActionLabel(_ title: String, color: Color) -> some View {
        Text(title).font(CosmosType.font(13)).foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    /// 保留仓库的统一保存和错误反馈。
    private func toggleProjectPin(_ project: ProjectRecord) {
        do { try repository.setProjectPinned(project.id, pinned: project.pinnedAt == nil) }
        catch { show(error.localizedDescription) }
    }

    /// 左右滑只露出操作，松手后仍需点按。普通点击打开原编辑页。
    private func ideaCard(_ idea: IdeaRecord, number: String, column: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        return ProjectSwipeRow(
            id: idea.id, reveal: $homeReveal,
            rightSwipe: .init(title: "归类", identifier: "home-swipe-classify", width: 54,
                              ink: Cosmos.color(0x5F6E62), tracking: 0, action: { route = .classify(idea.id) }),
            leftSwipe: .init(title: "删除", identifier: "home-swipe-delete", width: 54,
                             ink: Cosmos.danger, tracking: 0, action: { softDelete(idea) }),
            animatesReveal: false
        ) {
            Button {
                if homeReveal != nil { homeReveal = nil }
                else { openIdea(idea.id) }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(number).font(CosmosType.font(12)).monospacedDigit()
                        .foregroundStyle(Cosmos.secondary)
                        .frame(width: column, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(idea.text).font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(ideaTimeLabel(idea.createdAt)).font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
                .background(Cosmos.surface, in: shape)
                .overlay(shape.strokeBorder(Cosmos.color(0xEAE2D8), lineWidth: 1 / displayScale))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第\(number)条，\(idea.text)")
            .accessibilityIdentifier("home-idea-card")
            .accessibilityAction(named: "显示归类") { homeReveal = .init(rowID: idea.id, direction: .right) }
            .accessibilityAction(named: "显示删除") { homeReveal = .init(rowID: idea.id, direction: .left) }
            .draggable(HomeIdeaDrag(id: idea.id, scope: homeDragScope))
        }
    }

    /// 模态抽屉在右侧留出原首页，可用关闭按钮或点击遮罩收起。
    private var menuDrawer: some View {
        GeometryReader { available in
            let drawerWidth = min(330, max(0, available.size.width - 48))
            ZStack(alignment: .leading) {
                Button { showsMenu = false } label: {
                    Color.clear
                        .frame(width: available.size.width - drawerWidth)
                        .frame(maxHeight: .infinity)
                        .background { Color.black.opacity(0.22).ignoresSafeArea(.container, edges: [.top, .bottom, .trailing]) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭项目菜单")
                .frame(maxWidth: .infinity, alignment: .trailing)
                LocalMenuDrawer(repository: repository, deletionError: menuDeletionError, sync: sync,
                                pauseAutoStop: $pauseAutoStop, action: handleMenu)
                    .frame(width: drawerWidth)
                    .background {
                        Cosmos.surface.ignoresSafeArea(.container, edges: [.top, .bottom, .leading])
                    }
                    .accessibilityAction(.escape) { showsMenu = false }
            }
        }
    }

    /// 在卡片以外的区域沿用右滑开菜单，纵向拖动留给列表。
    @ViewBuilder
    private var menuSwipeSurface: some View {
        let surface = Color.clear.contentShape(Rectangle()).onTapGesture { homeReveal = nil }
        if #available(iOS 18.0, *) {
            surface.gesture(ProjectRowPan(onUpdate: { _ in }, onEnd: { distance in
                if distance > 52 { openMenu() }
            }, onCancel: {}, rightwardOnly: true))
        } else {
            surface.simultaneousGesture(DragGesture().onEnded { value in
                if value.translation.width > 52 && abs(value.translation.height) < value.translation.width {
                    openMenu()
                }
            })
        }
    }

    /// 菜单打开时收起行操作和键盘，保留已经输入的草稿。
    private func openMenu() {
        homeCardMenu = nil
        homeReveal = nil
        menuDeletionError = nil
        homeCapture?.interrupted()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        showsMenu = true
    }

    /// 记录进入搜索前首页是否正在输入，返回时按原状态恢复。
    private func openSearch() {
        homeCardMenu = nil
        homeReveal = nil
        restoreHomeKeyboardAfterSearch = homeInputFocused
        path.append(.search)
    }

    /// 只在前台消费系统请求，在现有首页编辑器内开始录音或唤起键盘。
    private func openQuickCaptureIfReady() {
        guard scenePhase == .active, let mode = quickCapture.take() else { return }
        guard route == nil, !showingExporter, pendingDeletion == nil else {
            show("请先完成当前操作，再打开快记。")
            return
        }
        showsMenu = false
        homeCardMenu = nil
        homeReveal = nil
        restoreHomeKeyboardAfterSearch = false
        path.removeAll()
        restoreVoice(in: nil)
        guard let homeCapture else { return }
        homeCapture.sceneActive()
        if mode == .voice {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            homeCapture.beginQuickCapture(pauseAutoStop: pauseAutoStop)
        } else {
            homeCapture.interrupted()
            homeCapture.requestKeyboard()
        }
    }

    /// 首页和每个项目独立恢复草稿，切换页面时停止旧页面收音。
    private func restoreVoice(in projectID: UUID?) {
        if let voice, voice.draft.projectID == projectID { return }
        voice?.interrupted()
        if let existing = projectID.flatMap({ drafts[$0] }) ?? (projectID == nil ? homeCapture : nil) {
            voice = existing
            if scenePhase == .active { existing.sceneActive() }
            return
        }

        let file = ThoughtBoardApp.draftFile(projectID: projectID)
        let alreadySaved: (UUID) -> Bool = { id in repository.ideas.contains { $0.id == id } }
        let recoverDraft: (() throws -> Void)? = projectID == nil ? {
            // 旧版默认项目仍存在时，其草稿属于该真实项目。如果两份首页草稿并存，先保留当前一份。
            let legacyID = BoardRepository.unclassifiedID
            guard !repository.containsProject(legacyID) else { return }
            let legacyFile = ThoughtBoardApp.draftFile(projectID: legacyID)
            guard let legacy = try legacyFile.load(), legacy.projectID == legacyID, !legacy.text.isEmpty else { return }
            if alreadySaved(legacy.id) { try legacyFile.remove() }
            else { try legacyFile.move(legacy, to: file, projectID: nil) }
        } : nil
        let capture = VoiceCaptureState(projectID: projectID, service: makeSpeechCaptureService(), file: file,
                                        isAlreadySaved: alreadySaved, recoverDraft: recoverDraft) { draft in
            let idea = try repository.createIdea(text: draft.text, source: draft.source, projectID: projectID, id: draft.id)
            if projectID == nil { revealHomeSave(idea.id) }
            else { lastProjectSave = idea.id }
        }
        if scenePhase != .active { capture.sceneInactive(background: scenePhase == .background) }
        capture.open()
        if let projectID { drafts[projectID] = capture }
        else { homeCapture = capture }
        voice = capture
    }

    /// 全部项目面板会盖住未归类列表，发送或读回新念头后收起面板再定位。
    private func revealHomeSave(_ id: UUID) {
        homeProjectsExpanded = false
        lastHomeSave = id
    }

    /// 新建、项目导航和本机设置沿用原入口。
    private func handleMenu(_ action: LocalMenuAction) {
        if case .deleteProject(let id) = action {
            menuDeletionError = nil
            pendingDeletion = repository.deletionRequest(for: id)
            return
        }
        showsMenu = false
        switch action {
        case .close, .deleteProject: break
        case .openProject(let id): path.append(.project(id))
        case .trash: path.append(.trash)
        case .newProject: route = .project(nil)
        case .about: route = .about
        case .sync: route = .sync
        case .authorizeVoice:
            restoreVoice(in: nil)
            Task { await homeCapture?.authorizeQuickCapture() }
        case .export: export()
        }
    }

    /// 固定打开时的快照，远端刷新不能覆盖还在编辑的正文。
    private func openIdea(_ id: UUID) {
        editingIdea = repository.ideas.first { $0.id == id && $0.deletedAt == nil }
        if editingIdea != nil { route = .idea(id) }
    }

    @ViewBuilder
    private func sheet(_ value: BoardRoute) -> some View {
        switch value {
        case .classify(let id):
            IdeaProjectPicker(projects: repository.projects, onClose: { route = nil }) { project in
                try repository.classifyUnassignedIdea(id, into: project.id)
                route = nil
            }
        case .idea(let id):
            if let idea = editingIdea, idea.id == id {
                IdeaEditSheet(idea: idea, projects: repository.projects) { text, projectID in
                    try repository.saveEditedIdea(idea, text: text, projectID: projectID, host: false)
                    sync?.refreshStatus()
                    if sync?.conflicts.isEmpty == false {
                        show("有同步冲突，请在「局域网同步」选择保留的版本。")
                    }
                    route = nil
                } onClose: { route = nil }
            }
        case .project(let id):
            let deletion = id.flatMap { repository.deletionRequest(for: $0) }
            ProjectEditSheet(project: deletion?.project,
                             existingNames: repository.projects.filter { $0.id != id }.map(\.name),
                             deletion: deletion) { name, color in
                if let id { try repository.updateProject(id, name: name, colorToken: color) }
                else { try repository.createProject(name: name, colorToken: color) }
                route = nil
            } onClose: { route = nil } onDelete: { request in
                try deleteProject(request)
                route = nil
            }
        case .about:
            AboutSheet { route = nil }
        case .sync:
            if let sync { SyncSettingsView(sync: sync) }
        }
    }

    /// 所有入口共用同一个提交。保存失败时保留当前页面、项目和念头。
    private func deleteProject(_ request: ProjectDeletion) throws {
        try repository.deleteProject(request)
        let id = request.project.id
        drafts.removeValue(forKey: id)
        if path.last == .project(id) { path.removeLast() }
    }

    /// 保留原有的系统文件选择器和本机数据格式。
    private func export() {
        do {
            exportDocument = BoardExportDocument(data: try repository.exportData(driftEnabled: false))
            showingExporter = true
        } catch { show("没能导出，请再试一次。") }
    }

    private var exportName: String {
        "小念头-" + Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }

    /// 使用刚保存的快照验证撤销目标，避免覆盖随后发生的编辑。
    private func moveToUnclassified(_ item: IdeaRecord) {
        guard let original = item.projectID else { return }
        do {
            try repository.moveToUnclassified(item.id)
            let moved = repository.ideas.first { $0.id == item.id }
            show("已移到未归类念头列表", undo: {
                guard let moved, repository.ideas.first(where: { $0.id == item.id }) == moved else { return }
                do { try repository.updateIdea(item.id, text: item.text, projectID: original) }
                catch { show("没能撤销，念头还在首页。") }
            })
        } catch { show("没能移动，念头还在这里。") }
    }

    /// 首页软删除保留原记录，并提供就地撤销。
    private func softDelete(_ idea: IdeaRecord) {
        do {
            try repository.softDeleteIdea(idea.id)
            show("已删除念头", undo: {
                do { try repository.restoreIdea(idea.id) }
                catch { show("没能撤销删除，请再试一次。") }
            })
        } catch { show(error.localizedDescription) }
    }

    /// 每条可撤销操作独立保留五秒的可见时间。
    private func show(_ message: String, undo: (() -> Void)? = nil) {
        let entry = Notice(text: message, actionLabel: undo == nil ? nil : "撤销", action: undo.map { action in
            { advanceNotice(); action() }
        })
        if notice?.action != nil { queuedNotices.append(entry) }
        else { notice = entry }
    }

    private func advanceNotice() {
        notice = queuedNotices.isEmpty ? nil : queuedNotices.removeFirst()
    }
}

private struct HomeCardMenuAnchor: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
}

/// 展开的项目区独占滚动空间。旧版系统继续使用原生滚动指示条。
private struct HomeProjectScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let scroll = ScrollView { content() }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("home-all-projects")
        if #available(iOS 18, *) {
            scroll.modifier(HomeProjectScrollThumb())
        } else {
            scroll.scrollIndicatorsFlash(onAppear: true)
        }
    }
}

@available(iOS 18, *)
private struct HomeProjectScrollThumb: ViewModifier {
    private struct Metrics: Equatable {
        var height: CGFloat = 0
        var content: CGFloat = 0
        var offset: CGFloat = 0

        var range: CGFloat { max(0, content - height) }
    }

    @State private var position = ScrollPosition()
    @State private var metrics = Metrics()

    /// 同一份滚动位置用于列表手势和右侧滑块。
    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Metrics.self) { geometry in
                Metrics(height: geometry.containerSize.height,
                        content: geometry.contentSize.height,
                        offset: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, value in
                metrics = value
            }
            .overlay(alignment: .trailing) {
                if metrics.range > 1, metrics.height > 24 {
                    thumb
                }
            }
    }

    /// 只在溢出时显示滑块，触控区域延伸至右侧留白。
    private var thumb: some View {
        let trackHeight = metrics.height - 12
        let thumbHeight = min(trackHeight, max(28, trackHeight * metrics.height / metrics.content))
        let travel = trackHeight - thumbHeight
        let progress = min(1, metrics.offset / metrics.range)
        return ZStack(alignment: .top) {
            Capsule().fill(Cosmos.line).frame(width: 2, height: trackHeight)
            Capsule().fill(Cosmos.secondary.opacity(0.70)).frame(width: 4, height: thumbHeight)
                .offset(y: travel * progress)
        }
        .frame(width: 20, height: trackHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard travel > 0 else { return }
            let fraction = min(1, max(0, (value.location.y - thumbHeight / 2) / travel))
            position.scrollTo(y: metrics.range * fraction)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("项目滚动滑块")
        .accessibilityValue("\(Int((progress * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: position.scrollTo(y: min(metrics.range, metrics.offset + metrics.height))
            case .decrement: position.scrollTo(y: max(0, metrics.offset - metrics.height))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("home-project-scroll-thumb")
    }
}

/// 拖拽只传本次首页的标识和念头 ID，不导出正文。
private struct HomeIdeaDrag: Codable, Transferable {
    let id: UUID
    let scope: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data).visibility(.ownProcess)
    }
}

struct Notice {
    let id = UUID()
    let text: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
}

private enum BoardDestination: Hashable {
    case project(UUID), trash, search

    var projectID: UUID? {
        if case .project(let id) = self { return id }
        return nil
    }
}

private enum BoardRoute: Identifiable {
    case classify(UUID), idea(UUID), project(UUID?), about, sync
    var id: String {
        switch self {
        case .classify(let id): "classify-\(id)"
        case .idea(let id): "idea-\(id)"
        case .project(let id): "project-\(id?.uuidString ?? "new")"
        case .about: "about"
        case .sync: "sync"
        }
    }
}
