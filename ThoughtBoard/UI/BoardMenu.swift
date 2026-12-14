import SwiftUI

/// 展示同步会话中的实际状态，隔离测试不启动同步服务。
@MainActor
private func syncSummary(_ sync: BoardSyncSession?) -> String {
    guard let sync else { return "不可用" }
    let conflicts = sync.conflicts.count + sync.remoteConflictCount
    if conflicts > 0 { return "\(conflicts) 项冲突" }
    if sync.hasPendingChanges { return "待同步" }
    return sync.paired ? "已配对" : "未配对"
}

/// 入口和项目管理共用底部面板。项目少时按内容收起，项目多时仅滚动列表。
struct BoardMenu: View {
    let repository: BoardRepository
    let sync: BoardSyncSession?
    let action: (LocalMenuAction) -> Void
    @State private var managing = false
    @ScaledMetric private var rowHeight: CGFloat = 54
    private var projectTrashCount: Int { repository.deletedProjects.count }
    private var ideaTrashCount: Int { repository.deletedIdeas(in: nil).count }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                Button { action(.close) } label: {
                    Cosmos.ink.opacity(0.45).ignoresSafeArea().contentShape(Rectangle())
                }
                .accessibilityLabel("关闭菜单")
                VStack(spacing: 0) {
                    Capsule().fill(Cosmos.color(0xD9D8E0)).frame(width: 40, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                        .gesture(DragGesture().onEnded { if $0.translation.height > 36 { action(.close) } })
                        .accessibilityHidden(true)
                    if managing {
                        projectPanel(height: geometry.size.height)
                    } else {
                        ViewThatFits(in: .vertical) {
                            panel.fixedSize(horizontal: false, vertical: true)
                            ScrollView { panel }
                        }
                    }
                }
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                        .fill(.white).ignoresSafeArea(edges: .bottom)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAction(.escape) { action(.close) }
        }
    }

    @ViewBuilder
    private func projectPanel(height: CGFloat) -> some View {
        let counts = Dictionary(grouping: repository.ideas.filter { $0.deletedAt == nil }, by: \.projectID)
        let projects = repository.projects
        VStack(spacing: 8) {
            HStack {
                RoundControl(icon: "chevron.left", label: "返回菜单") { managing = false }
                    .accessibilityIdentifier("menu-back")
                Spacer()
                Text("项目管理").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                RoundControl(icon: "xmark", label: "关闭项目菜单") { action(.close) }
                    .accessibilityIdentifier("menu-close")
            }
            if !projects.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(projects) { project in
                            let count = counts[project.id]?.count ?? 0
                            HStack(spacing: 6) {
                                // 点按才进入项目。横滑越过整行时不响应按钮松手动作。
                                HStack {
                                    Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 13, height: 13)
                                    Text(project.name).lineLimit(2)
                                    Spacer(minLength: 4)
                                    Text("\(count) 条").font(.subheadline).foregroundStyle(Cosmos.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: max(44, rowHeight))
                                .contentShape(Rectangle())
                                .onTapGesture { action(.openProject(project.id)) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { action(.openProject(project.id)) }
                                .accessibilityLabel(project.name)
                                .accessibilityValue("\(count) 个念头")
                                .accessibilityIdentifier("menu-project-row")
                                Button { action(.editProject(project.id)) } label: {
                                    Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .accessibilityLabel("编辑\(project.name)")
                                .accessibilityIdentifier("menu-edit-project")
                            }
                        }
                    }
                }
                .frame(height: min(max(44, rowHeight) * CGFloat(projects.count), max(44, (height - 175) * 0.72)))
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("drawer-projects")
            }
            Button { action(.newProject) } label: {
                Label("新建项目", systemImage: "plus").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white).background(Cosmos.ink, in: Capsule())
            }
            .accessibilityIdentifier("new-project")
        }
        .foregroundStyle(Cosmos.ink)
        .padding(.horizontal, 22).padding(.bottom, 8)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            row("项目管理", "folder") { managing = true }
                .accessibilityIdentifier("menu-manage-projects")
            row("回收站", "trash", value: "\(projectTrashCount + ideaTrashCount)") { action(.trash) }
                .accessibilityValue(ideaTrashCount == 0 ? "\(projectTrashCount) 个项目"
                                    : "\(projectTrashCount) 个项目，\(ideaTrashCount) 条念头")
                .accessibilityIdentifier("menu-trash")
            row("Mac 同步", "arrow.triangle.2.circlepath", value: syncSummary(sync)) { action(.sync) }
                .disabled(sync == nil).accessibilityIdentifier("menu-sync")
            row("设置", "gearshape") { action(.settings) }
                .accessibilityIdentifier("menu-settings")
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 6)
    }

    private func row(_ title: String, _ icon: String, value: String? = nil,
                     perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 24).accessibilityHidden(true)
                Text(title)
                Spacer()
                if let value {
                    Text(value).font(.subheadline).foregroundStyle(Cosmos.secondary)
                } else {
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
            }
            .foregroundStyle(Cosmos.ink)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

/// 设置只绑定现有的本机偏好和操作，保留原导出、语音授权、版本及配对入口。
struct BoardSettings: View {
    @Environment(BoardAppearance.self) private var appearance
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PhoneReminderCenter.previewKey) private var previewText = false
    @Binding var pauseAutoStop: Bool
    let sync: BoardSyncSession?
    let action: (LocalMenuAction) -> Void

    var body: some View {
        @Bindable var model = appearance
        VStack(alignment: .leading, spacing: 12) {
            RoundControl(icon: "chevron.left", label: "返回首页", size: 44) { dismiss() }
                .accessibilityIdentifier("settings-back")
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("设置").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    section("外观") {
                        setting("每天换色", "今天是「\(appearance.palette.title)」", isOn: $model.daily)
                            .accessibilityIdentifier("settings-daily")
                        if !appearance.daily { paletteChoices }
                        setting("俏皮话", "问候和提示随时间与状态变化", isOn: $model.playful)
                            .accessibilityIdentifier("settings-playful")
                    }
                    section("语音") {
                        setting("停顿自动结束", "出字后静音 3 秒或文字 5 秒不变时停麦", isOn: $pauseAutoStop)
                            .accessibilityIdentifier("menu-voice-pause-auto-stop")
                        link("启用语音快记", action: .authorizeVoice)
                            .accessibilityHint("提前授权麦克风和语音识别，方便直接录音")
                            .accessibilityIdentifier("menu-authorize-voice")
                    }
                    section("待办提醒") {
                        setting("显示待办正文", "开启后，锁屏通知可能显示待办内容", isOn: $previewText)
                            .accessibilityIdentifier("settings-reminder-preview")
                    }
                    section("数据") {
                        link("导出数据", action: .export).accessibilityIdentifier("settings-export")
                        link("Mac 同步", value: syncSummary(sync), action: .sync)
                            .disabled(sync == nil).accessibilityIdentifier("settings-sync")
                    }
                    section("关于") {
                        link("版本", value: version, action: .about).accessibilityIdentifier("settings-version")
                    }
                }
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22).padding(.top, 6)
        .foregroundStyle(Cosmos.ink)
        .background(appearance.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(release) (\(build))"
    }

    private func section<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(Cosmos.secondary).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: rows)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(.white, in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
        }
    }

    private func setting(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Cosmos.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(appearance.accent)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .frame(minHeight: 54)
        .padding(.vertical, 4)
    }

    private var paletteChoices: some View {
        VStack(alignment: .leading) {
            Text("固定一套").font(.subheadline).foregroundStyle(Cosmos.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 6) {
                ForEach(ThemePalette.allCases, id: \.self) { palette in
                    let selected = appearance.fixed == palette
                    Button { appearance.fixed = palette } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Cosmos.color(palette.colors.accent))
                                .frame(width: 20, height: 20)
                                .overlay {
                                    if selected { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) }
                                }
                            Text(palette.title).font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(palette.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-palette-" + palette.rawValue)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func link(_ title: String, value: String? = nil, action command: LocalMenuAction) -> some View {
        Button { action(command) } label: {
            HStack {
                Text(title)
                Spacer()
                if let value { Text(value).font(.subheadline).foregroundStyle(Cosmos.secondary) }
                Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
    }
}
