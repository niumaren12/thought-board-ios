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
    @State private var path: [BoardDestination] = []
    @State private var route: BoardRoute?
    @State private var editingIdea: IdeaRecord?
    @State private var showsMenu = false
    @State private var homeReveal: ProjectSwipeReveal?
    @State private var homeDragScope = UUID()
    @State private var tabOrder: [UUID] = []
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var movingTab: UUID?
    @State private var homeDropProject: UUID?
    @State private var voice: VoiceCaptureState?
    @State private var homeCapture: VoiceCaptureState?
    @State private var homeDockExpanded = false
    @State private var homeInputFocused = false
    @State private var keyboardVisible = false
    @State private var restoreHomeKeyboardAfterSearch = false
    @State private var greetingHeight: CGFloat = 0
    @State private var scope = IdeaScope.all
    @State private var anchors: [IdeaScope: UUID] = [:]
    @State private var swipingForward = true
    @State private var endOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: BoardPage = .ideas
    @State private var appearance = BoardAppearance()
    @ScaledMetric(relativeTo: .title) private var tabSize: CGFloat = 28
    @ScaledMetric private var groupSize: CGFloat = 13
    @ScaledMetric private var hintSize: CGFloat = 14
    @State private var homeCardMenu: UUID?
    @State private var homeIdeasHeaderHeight: CGFloat = 0
    @State private var lastHomeSave: UUID?
    @State private var lastProjectSave: UUID?
    @State private var drafts: [UUID: VoiceCaptureState] = [:]
    @State private var notice: Notice?
    @State private var queuedNotices: [Notice] = []
    @State private var exportDocument: BoardExportDocument?
    @State private var showingExporter = false
    @AppStorage(PhoneReminderCenter.previewKey) private var previewText = false
    private let reminders = TodoNotificationRouter.shared

    private var readyForNotice: UUID? {
        guard scenePhase == .active, route == nil, !showingExporter, voice?.isCapturing != true else { return nil }
        return reminders.queue.first?.id
    }

    var body: some View {
        NavigationStack(path: $path) {
            home
                .navigationDestination(for: BoardDestination.self) { destination in
                    switch destination {
                    case .settings:
                        BoardSettings(pauseAutoStop: $pauseAutoStop, sync: sync, action: handleMenu)
                    case .trash:
                        ProjectTrash(repository: repository)
                    case .search:
                        IdeaSearchView(repository: repository, onOpenProject: openProject, onOpenIdea: openIdea)
                    }
                }
        }
        .modifier(VoiceCaptureLifecycle(capture: voice))
        // 交互式收起键盘后，编辑器仍可能是第一响应者。底栏跟随键盘，不跟随焦点。
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .task { restoreVoice(in: scope.projectID) }
        .onChange(of: quickCapture.pending?.id, initial: true) { _, _ in openQuickCaptureIfReady() }
        .onChange(of: scenePhase) { _, _ in openQuickCaptureIfReady() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { sync?.stopPhoneSync(); return }
            do {
                let knownIDs = Set(repository.ideas.map(\.id))
                try repository.reload()
                // 文字快捷指令写入同一份库，回前台时露出新出现的首页首条。
                if scope.projectID == nil, let newest = repository.activeIdeas(in: nil).first(where: { $0.entryKind == .idea }), !knownIDs.contains(newest.id) {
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
                try? await Task.sleep(for: .seconds(sync.pollSeconds))
            }
        }
        .onChange(of: repository.contentRevision) { _, _ in
            if scenePhase == .active && sync?.hasPendingChanges == true { sync?.synchronize() }
        }
        .onChange(of: path) { _, _ in restoreVoice(in: scope.projectID) }
        .onChange(of: repository.projects.map(\.id)) { _, ids in
            if let id = scope.projectID, !ids.contains(id) { selectScope(.all) }
        }
        .onChange(of: route?.id) { _, value in
            if value != nil {
                homeReveal = nil
                voice?.interrupted()
            }
        }
        .tint(appearance.accent)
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
        .environment(appearance)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            appearance.refresh()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                appearance.refresh()
                guard let end = Calendar.current.dateInterval(of: .hour, for: .now)?.end else { return }
                try? await Task.sleep(for: .seconds(max(1, end.timeIntervalSinceNow)))
            }
        }
        .onChange(of: readyForNotice, initial: true) { _, id in
            if let id, reminders.queue.first?.id == id { handleReminder(reminders.queue.removeFirst()) }
        }
        .task(id: "\(previewText)-\(scenePhase == .active)-\(repository.contentRevision)-\(TodoPlan.key(appearance.date))") {
            guard scenePhase == .active, ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"] == nil else { return }
            do {
                try await TodoReminders.refresh(repository.todos, center: PhoneReminderCenter())
            } catch is CancellationError {
                return
            } catch BoardRepositoryError.notificationsOff {
                show(BoardRepositoryError.notificationsOff.localizedDescription)
            } catch {
                show("待办已保留，部分提醒未排入。请稍后重新打开小念头。")
            }
        }
        .task(id: notice?.id) {
            guard let id = notice?.id else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, notice?.id == id else { return }
            advanceNotice()
        }
    }

    private var home: some View {
        Group {
            if page == .organize {
                OrganizeView(repository: repository, notice: notice, onNotice: show,
                             openMenu: openMenu, switchPage: { page = $0 })
            } else if page == .memos {
                MemoPage(repository: repository, notice: notice, search: openSearch,
                         create: { route = .memo(nil, $0) }, open: openIdea, switchPage: { page = $0 })
            } else if page == .todos {
                TodoPage(repository: repository, notice: notice, openMenu: openMenu,
                         switchPage: { page = $0 }, schedule: { route = .schedule($0) },
                         edit: openIdea, remove: softDelete, onNotice: show)
            } else {
                writingHome
            }
        }
        .background(appearance.background.ignoresSafeArea())
        .allowsHitTesting(!showsMenu && homeCapture?.isQuickCapture != true)
        .accessibilityHidden(showsMenu || homeCapture?.isQuickCapture == true)
        .overlay {
            if showsMenu {
                BoardMenu(repository: repository, sync: sync, action: handleMenu)
            }
        }
        .overlay {
            if let homeCapture, homeCapture.isQuickCapture {
                ListeningPage(capture: homeCapture)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard path.isEmpty, restoreHomeKeyboardAfterSearch else { return }
            restoreHomeKeyboardAfterSearch = false
            writingCapture?.requestKeyboard()
        }
    }

    /// 项目和全部共用标题、标签和菜单；输入条随各自草稿切换，键盘出现时收起底栏。
    private var writingHome: some View {
        VStack(spacing: 0) {
            if let id = scope.projectID, let project = repository.projects.first(where: { $0.id == id }) {
                ProjectDetail(
                    project: project, repository: repository, capture: drafts[id], lastSave: $lastProjectSave,
                    onEditIdea: openIdea, onEditProject: { route = .project(id) },
                    onMoveToUnclassified: moveToUnclassified, onNotice: show, notice: notice,
                    onFocus: { homeInputFocused = $0 }, onSwipe: pageSwipe, onMenu: openMenu,
                    heading: { actions, selecting, expanded in
                        AnyView(writingHeader(selecting: selecting, expanded: expanded) { actions })
                    },
                    bottomBar: AnyView(bottomBar)
                )
                .id(id)
                .offset(x: endOffset)
            } else {
                feed
            }
        }
        .background(appearance.background.ignoresSafeArea())
        .overlayPreferenceValue(HomeCardMenuAnchor.self) { anchors in
            if let id = homeCardMenu, let anchor = anchors[id],
               let project = repository.projects.first(where: { $0.id == id }) {
                GeometryReader { geometry in
                    homeCardActions(project, card: geometry[anchor], viewport: geometry.size)
                }
            }
        }
    }

    private func writingHeader<Actions: View>(selecting: Bool, expanded: Bool,
                                               @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(appearance.date.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.subheadline).foregroundStyle(Cosmos.secondary)
                Spacer(minLength: 0)
                if !selecting {
                    RoundControl(icon: "magnifyingglass", label: "搜索", size: 44, action: openSearch)
                        .accessibilityIdentifier("home-search")
                        .disabled(writingCapture?.isCapturing == true)
                }
                actions()
            }
            .padding(.horizontal, 22).padding(.top, 6)
            .background { if !selecting { menuSwipeSurface } }

            if !expanded {
                projectTabs.disabled(selecting || writingCapture?.isCapturing == true)
                Text(appearance.greeting)
                    .font(.system(size: hintSize))
                    .foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background { if !selecting { menuSwipeSurface } }
                    .accessibilityIdentifier("home-greeting")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { greetingHeight = $0 }
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if !keyboardVisible {
            BoardTabs(page: .ideas) { target in
                homeCardMenu = nil
                homeReveal = nil
                homeInputFocused = false
                page = target
            }
            .disabled(writingCapture?.isCapturing == true)
        }
    }

    private var feed: some View {
        VStack(spacing: 0) {
            writingHeader(selecting: false, expanded: homeDockExpanded) {
                RoundControl(icon: "ellipsis", label: "打开菜单", size: 44, action: openMenu)
                    .accessibilityIdentifier("home-menu")
            }
            GeometryReader { writingArea in
                VStack(spacing: 0) {
                    homeList(scope)
                        .id(scope)
                        .transition(reduceMotion ? .identity : .push(from: swipingForward ? .trailing : .leading))
                        .offset(x: endOffset)
                        .clipped()
                        .opacity(homeDockExpanded ? 0 : 1)
                        .allowsHitTesting(!homeDockExpanded)
                        .accessibilityHidden(homeDockExpanded)
                    if let notice, !homeDockExpanded {
                        QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
                    }
                    if let capture = writingCapture {
                        InputDock(placeholder: appearance.placeholder, capture: capture, onFocus: { focused in
                            homeInputFocused = focused
                            if focused { homeReveal = nil }
                        }, maximumHeight: writingArea.size.height + (homeDockExpanded ? 0 : greetingHeight + homeIdeasHeaderHeight) - 8,
                        upperContentHeight: greetingHeight + homeIdeasHeaderHeight + (notice == nil ? 0 : 52),
                        onExpanded: { homeDockExpanded = $0 }, alwaysShowsSend: false)
                        .id(scope.projectID)
                    }
                    if !homeDockExpanded { bottomBar }
                }
            }
        }
        .overlay(alignment: .leading) { menuSwipeSurface.frame(width: 18).accessibilityHidden(true) }
    }

    /// 「全部」复用快照的创建时间顺序，排除已移入回收站的项目。
    private func homeList(_ selected: IdeaScope) -> some View {
        let ideas = (selected == .all ? repository.allActiveIdeas : repository.activeIdeas(in: selected.projectID))
            .filter { $0.entryKind == .idea }
        // 按连续日期区段展示，保留未归类的历史手动顺序。
        let today = Calendar.current.dateInterval(of: .day, for: appearance.date)
        let groups = HomeIdeaSection.group(ideas, today: today)
        let names = Dictionary(repository.projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(groups, id: \.offset) { section in
                            ideaSection(section.title, ideas: section.ideas, offset: section.offset, names: names)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
                    .background { menuSwipeSurface }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("home-ideas")
                .scrollPosition(id: Binding<UUID?>(
                    get: { anchors[selected] },
                    set: { if let id = $0, scope == selected { anchors[selected] = id } }
                ), anchor: .top)
                .onChange(of: homeDockExpanded ? nil : lastHomeSave, initial: true) { _, id in
                    guard let id else { return }
                    scroll.scrollTo(id, anchor: .top)
                    lastHomeSave = nil
                }
            }
        }
    }

    @ViewBuilder
    private func ideaSection(_ title: String, ideas: [IdeaRecord], offset: Int, names: [UUID: String]) -> some View {
        if !ideas.isEmpty {
            Text("\(title) · \(ideas.count)")
                .font(.system(size: groupSize)).foregroundStyle(Cosmos.ink)
                .padding(.horizontal, 12).frame(minHeight: 30)
                .background(Cosmos.color(ThemeTokens.Color.anytime), in: Capsule())
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(ideas.enumerated()), id: \.element.id) { index, idea in
                let name = idea.projectID.flatMap { names[$0] } ?? "未归类"
                ideaCard(idea, index: offset + index, projectName: scope == .all ? name : nil).id(idea.id)
            }
        }
    }

    /// 只在本机保存标签顺序，不向另一台设备写项目时间。置顶仍按原有置顶时间排在前面。
    private var tabPreference: String {
        "board.tabOrder." + (ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"] ?? "local")
    }

    private var tabs: [ProjectRecord] {
        ProjectTabs.sorted(repository.projects, order: tabOrder)
    }

    private func saveTabs(_ ids: [UUID]) {
        tabOrder = ids
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: tabPreference)
    }

    private func finishTabDrag(_ project: ProjectRecord, targetX: CGFloat?) {
        homeReveal = nil
        guard let targetX else {
            homeCardMenu = project.id
            return
        }
        let group = tabs.filter { $0.pinnedAt == nil }
        guard project.pinnedAt == nil,
              let target = group.min(by: {
                  abs((tabFrames[$0.id]?.midX ?? .infinity) - targetX)
                  < abs((tabFrames[$1.id]?.midX ?? .infinity) - targetX)
              }) else { show("请先取消置顶再拖动。"); return }
        saveTabs(ProjectTabs.move(project.id, to: target.id, in: tabOrder))
    }

    private var projectTabs: some View {
        let counts = repository.activeCounts
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    scopeTab("全部", unassigned: false)
                    scopeTab("未归类", unassigned: true)
                    ForEach(tabs) { project in
                        homeProjectCard(project, count: counts[project.id] ?? 0)
                    }
                    RoundControl(icon: "plus", label: "新建项目", size: 44) { route = .project(nil) }
                        .accessibilityIdentifier("home-new-project")
                }
                .padding(.horizontal, 22)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("home-all-projects")
            .onChange(of: scope, initial: true) { _, value in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo(value, anchor: value == .all ? .leading : .center)
                }
            }
            .onChange(of: repository.projects.map(\.id), initial: true) { _, ids in
                guard !ids.isEmpty else { return }
                let stored = UserDefaults.standard.stringArray(forKey: tabPreference)?.compactMap(UUID.init(uuidString:)) ?? []
                let updated = ProjectTabs.reconcile(stored, with: ids)
                if tabOrder != updated { saveTabs(updated) }
                proxy.scrollTo(scope, anchor: scope == .all ? .leading : .center)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { homeIdeasHeaderHeight = $0 }
    }

    private func scopeTab(_ label: String, unassigned: Bool) -> some View {
        let value = unassigned ? IdeaScope.unassigned : .all
        let selected = scope == value
        return Button {
            selectScope(value)
        } label: {
            tabTitle(label, selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(unassigned ? "home-unassigned-heading" : "home-all")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(value)
    }

    private func tabTitle(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.system(size: max(tabSize, 28), weight: .semibold))
            .foregroundStyle(selected ? Cosmos.ink : Cosmos.color(0x8A8995))
            .fixedSize()
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// 项目标签沿用项目详情、置顶菜单和未归类拖放入口。
    private func homeProjectCard(_ project: ProjectRecord, count: Int) -> some View {
        let targeted = homeDropProject == project.id
        let open = {
            homeReveal = nil
            selectScope(.project(project.id))
        }
        return HStack(spacing: 4) {
            tabTitle(project.name, selected: targeted || scope.projectID == project.id)
            if project.pinnedAt != nil {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Cosmos.secondary)
            }
        }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tabFrames[project.id] = $0 }
        .scaleEffect(movingTab == project.id ? 1.06 : 1)
        .overlay {
            TabTouchSurface(tap: open, holding: { held in
                movingTab = held ? project.id : nil
            }, release: { x in finishTabDrag(project, targetX: x) })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .id(IdeaScope.project(project.id))
        .accessibilityAddTraits(scope.projectID == project.id ? .isSelected : [])
        .accessibilityIdentifier("home-project-card")
        .accessibilityLabel(project.name)
        .accessibilityValue("\(count) 个念头")
        .accessibilityHint(project.pinnedAt == nil ? "" : "已置顶")
        .accessibilityAction(.default) { open() }
        .accessibilityAction(named: project.pinnedAt == nil ? "置顶" : "取消置顶") {
            toggleProjectPin(project)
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

    /// 长按项目标签仅置顶或取消置顶。
    private func homeCardActions(_ project: ProjectRecord, card: CGRect, viewport: CGSize) -> some View {
        let height: CGFloat = 48
        let width = min(104, viewport.width)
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
            }
            .buttonStyle(.plain)
            .frame(width: width, height: height)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Cosmos.line).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home-project-card-actions")
            .accessibilityAction(.escape) { homeCardMenu = nil }
            .offset(x: min(max(0, card.midX - width / 2), viewport.width - width), y: origin)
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
    private func ideaCard(_ idea: IdeaRecord, index: Int, projectName: String?) -> some View {
        let number = String(format: "%02d", index + 1)
        return ProjectSwipeRow(
            id: idea.id, reveal: $homeReveal,
            rightSwipe: .init(title: idea.projectID == nil ? "归类" : "编辑", identifier: "home-swipe-classify", width: 54,
                              ink: Cosmos.color(0x5F6E62), tracking: 0, action: {
                                  if idea.projectID == nil { route = .classify(idea.id) }
                                  else { openIdea(idea.id) }
                              }),
            leftSwipe: .init(title: "删除", identifier: "home-swipe-delete", width: 54,
                             ink: Cosmos.danger, tracking: 0, action: { softDelete(idea) }),
            animatesReveal: false, pageSwipe: pageSwipe
        ) {
            let card = Button {
                if homeReveal != nil { homeReveal = nil }
                else { openIdea(idea.id) }
            } label: {
                IdeaSummary(idea: idea, index: index, numbered: true, project: projectName)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第\(number)条，\(idea.text)")
            .accessibilityIdentifier("home-idea-card")
            .accessibilityAction(named: idea.projectID == nil ? "显示归类" : "显示编辑") { homeReveal = .init(rowID: idea.id, direction: .right) }
            .accessibilityAction(named: "显示删除") { homeReveal = .init(rowID: idea.id, direction: .left) }
            .accessibilityAction(named: "转为待办") { route = .schedule(TodoRequest([idea])) }
            if idea.projectID == nil {
                // 未归类行的长按专供拖动。点开编辑页也可直接转待办。
                card.draggable(HomeIdeaDrag(id: idea.id, scope: homeDragScope))
            } else {
                card.contextMenu {
                    Button("转为待办", systemImage: "checkmark.circle") { route = .schedule(TodoRequest([idea])) }
                }
            }
        }
    }

    private var writingCapture: VoiceCaptureState? {
        if let id = scope.projectID { return drafts[id] }
        return homeCapture
    }

    private func selectScope(_ target: IdeaScope) {
        guard writingCapture?.isCapturing != true else { return }
        homeReveal = nil
        homeCardMenu = nil
        if target.projectID != scope.projectID {
            homeInputFocused = false
            homeDockExpanded = false
            restoreVoice(in: target.projectID)
        }
        scope = target
    }

    /// 不在拖动过程中重算列表。松手才提交一次翻页，顶栏和输入区保持原位。
    private func pageSwipe(_ distance: CGFloat) {
        guard abs(distance) >= 52, path.isEmpty, route == nil, !showsMenu, homeCardMenu == nil,
              writingCapture?.isCapturing != true, !homeDockExpanded else { return }
        homeReveal = nil
        let order: [IdeaScope] = [.all, .unassigned] + tabs.map { .project($0.id) }
        guard let index = order.firstIndex(of: scope) else { return }
        swipingForward = distance < 0
        let next = index + (swipingForward ? 1 : -1)
        if next < 0 { openMenu(); return }
        guard next < order.count else {
            if !reduceMotion {
                endOffset = -12
                withAnimation(.easeOut(duration: 0.18)) { endOffset = 0 }
            }
            return
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.19)) { selectScope(order[next]) }
    }

    @ViewBuilder
    private var menuSwipeSurface: some View {
        let surface = Color.clear.contentShape(Rectangle()).onTapGesture { homeReveal = nil }
        if #available(iOS 18.0, *) {
            surface.gesture(ProjectRowPan(onUpdate: { _ in }, onEnd: pageSwipe, onCancel: {}))
        } else {
            surface.simultaneousGesture(DragGesture().onEnded { value in
                if abs(value.translation.height) < abs(value.translation.width) { pageSwipe(value.translation.width) }
            })
        }
    }

    /// 菜单打开时收起行操作和键盘，保留已经输入的草稿。
    private func openMenu() {
        homeCardMenu = nil
        homeReveal = nil
        writingCapture?.interrupted()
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
        guard route == nil, !showingExporter else {
            show("请先完成当前操作，再打开快记。")
            return
        }
        showsMenu = false
        homeCardMenu = nil
        homeReveal = nil
        restoreHomeKeyboardAfterSearch = false
        page = .ideas
        if scope.projectID != nil { selectScope(.all) }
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
            if projectID == nil {
                revealHomeSave(idea.id)
                let count = repository.allActiveIdeas.prefix { Calendar.current.isDateInToday($0.createdAt) }.filter { $0.entryKind == .idea }.count
                show(appearance.phrase(.savedIdea, savedCount: count, changed: true))
            }
            else { lastProjectSave = idea.id }
        }
        if scenePhase != .active { capture.sceneInactive(background: scenePhase == .background) }
        capture.open()
        if let projectID { drafts[projectID] = capture }
        else { homeCapture = capture }
        voice = capture
    }

    /// 发送或读回新念头后定位当前列表。
    private func revealHomeSave(_ id: UUID) {
        lastHomeSave = id
    }

    /// 从搜索或项目管理返回同一个首页，避免切换目标后唤起上一个项目的键盘。
    private func openProject(_ id: UUID) {
        guard repository.projects.contains(where: { $0.id == id }) else { return }
        restoreHomeKeyboardAfterSearch = false
        path.removeAll()
        page = .ideas
        selectScope(.project(id))
    }

    /// 新建、项目导航和本机设置沿用原入口。
    private func handleMenu(_ action: LocalMenuAction) {
        showsMenu = false
        switch action {
        case .close: break
        case .editProject(let id): route = .project(id)
        case .openProject(let id): openProject(id)
        case .settings: path.append(.settings)
        case .trash: path.append(.trash)
        case .newProject: route = .project(nil)
        case .about: route = .about
        case .sync: route = .sync
        case .authorizeVoice:
            path.removeAll()
            restoreVoice(in: nil)
            Task { await homeCapture?.authorizeQuickCapture() }
        case .export:
            path.removeAll()
            export()
        }
    }

    /// 固定打开时的快照，远端刷新不能覆盖还在编辑的正文。
    /// 锁屏上的旧操作不能撤销完成、修改已改期任务，或覆盖编辑中的草稿。
    private func handleReminder(_ response: TodoNotificationRouter.Response) {
        let notice = response.notice
        guard let item = repository.todos.first(where: { $0.id == notice.itemID }) else {
            show("这条待办已移除。")
            return
        }
        switch response.action {
        case TodoNotificationRouter.complete, TodoNotificationRouter.tenMinutes, TodoNotificationRouter.tomorrow:
            guard notice.matches(item) else { show("这条待办已完成或安排已变更。"); return }
            if response.action == TodoNotificationRouter.complete {
                do {
                    if item.isRoutine { try repository.toggleFixed(item, on: notice.occurrence) }
                    else { try repository.toggleDone(item) }
                    show("已完成待办")
                } catch { show(error.localizedDescription) }
            } else {
                let tomorrow = response.action == TodoNotificationRouter.tomorrow
                Task {
                    do {
                        try await PhoneReminderCenter().remindAgain(notice, item: item, tomorrow: tomorrow)
                        show(tomorrow ? "明天再提醒" : "10 分钟后再提醒")
                    } catch { show(error.localizedDescription) }
                }
            }
        default:
            showsMenu = false
            path = []
            page = .todos
            openIdea(item.id)
        }
    }

    private func openIdea(_ id: UUID) {
        editingIdea = repository.ideas.first { $0.id == id && $0.deletedAt == nil }
        if let editingIdea {
            route = editingIdea.entryKind == .memo ? .memo(editingIdea, nil) : .idea(id)
        }
    }

    @ViewBuilder
    private func sheet(_ value: BoardRoute) -> some View {
        switch value {
        case .memo(let item, let project):
            MemoEditor(repository: repository, original: item, projectID: project,
                       close: { route = nil }, onNotice: show)
        case .schedule(let request):
            TodoSheet(request: request, repository: repository, close: { route = nil }) { result in
                route = nil
                show("已保存待办") {
                    do { try repository.undoSchedule(result) }
                    catch { show(error.localizedDescription) }
                }
            }
        case .classify(let id):
            IdeaProjectPicker(projects: repository.projects, onClose: { route = nil }) { project in
                try repository.classifyUnassignedIdea(id, into: project.id)
                route = nil
            }
        case .idea(let id):
            if let idea = editingIdea, idea.id == id, idea.isRoutine {
                FixedTodoEditor(repository: repository, original: idea)
            } else if let idea = editingIdea, idea.id == id {
                IdeaEditSheet(idea: idea, projects: repository.projects, schedule: {
                    route = .schedule(TodoRequest([idea]))
                }) { original, text, projectID in
                    try repository.saveEditedIdea(original, text: text, projectID: projectID, host: false)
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
        if scope.projectID == id { selectScope(.all) }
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
    case trash, search, settings
}

private enum BoardRoute: Identifiable {
    case memo(IdeaRecord?, UUID?)
    case schedule(TodoRequest)
    case classify(UUID), idea(UUID), project(UUID?), about, sync
    var id: String {
        switch self {
        case .memo(let item, _): "memo-\(item?.id.uuidString ?? "new")"
        case .schedule(let request): "schedule-\(request.id)"
        case .classify(let id): "classify-\(id)"
        case .idea(let id): "idea-\(id)"
        case .project(let id): "project-\(id?.uuidString ?? "new")"
        case .about: "about"
        case .sync: "sync"
        }
    }
}

/// 与系统滚动视图共用手势仲裁。移动超过 8 点时长按失败，横滑直接交给滚动视图。
/// 按稳后通过同一个长按识别器读取松手位置，无需零距离拖动手势拦截滚动。
private struct TabTouchSurface: UIViewRepresentable {
    let tap: () -> Void
    let holding: (Bool) -> Void
    let release: (CGFloat?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 8
        let click = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click))
        click.require(toFail: press)
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(click)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.surface = self }

    @MainActor final class Coordinator: NSObject {
        var surface: TabTouchSurface
        private var startX: CGFloat = 0
        init(_ surface: TabTouchSurface) { self.surface = surface }

        @objc func click() { surface.tap() }

        @objc func press(_ sender: UILongPressGestureRecognizer) {
            let x = sender.location(in: nil).x
            switch sender.state {
            case .began:
                startX = x
                surface.holding(true)
            case .ended:
                surface.holding(false)
                surface.release(abs(x - startX) > 12 ? x : nil)
            case .failed, .cancelled:
                surface.holding(false)
            default: break
            }
        }
    }
}

/// 首屏横向浏览顺序复用顶部项目标签，项目 ID 不随置顶或重命名改变。
private enum IdeaScope: Hashable {
    case all, unassigned, project(UUID)

    var projectID: UUID? {
        if case .project(let id) = self { return id }
        return nil
    }
}
