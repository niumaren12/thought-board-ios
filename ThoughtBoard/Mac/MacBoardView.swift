import AppKit
import SwiftUI

struct MacBoardView: View {
    let repository: BoardRepository
    let sync: BoardSyncSession
    let copyText: (String) throws -> Void

    @State private var section: Section = .inbox
    @State private var selected: UUID?
    @State private var lastSave: UUID?
    @State private var drafts: [UUID: Draft] = [:]
    @State private var showsDeleted = false
    @State private var showsSync = false
    @State private var projectForm: ProjectForm?
    @State private var removal: Removal?
    @State private var message: String?
    @State private var copiedAt: Date?
    @Environment(\.colorScheme) private var colorScheme

    private static let accent = Color(red: 0.57, green: 0.33, blue: 0.22)
    private var paper: Color {
        colorScheme == .dark ? Color(nsColor: .textBackgroundColor) : Color(red: 1, green: 0.992, blue: 0.975)
    }
    private var listPaper: Color {
        colorScheme == .dark ? Color(nsColor: .controlBackgroundColor) : Color(red: 0.98, green: 0.962, blue: 0.938)
    }

    private enum Section: Hashable {
        case inbox, project(UUID), trash

        var projectID: UUID? {
            if case .project(let id) = self { return id }
            return nil
        }
    }

    private struct Draft {
        let id: UUID
        let original: IdeaRecord?
        var title: String
        var remainder: String?
        var project: UUID?
        private var separator = "\n"

        /// 第一行和正文共用原记录字符串，保留原有空行。
        init(id: UUID = UUID(), idea: IdeaRecord?, project: UUID?) {
            self.id = id
            original = idea
            self.project = project
            let text = idea?.text ?? ""
            if idea?.entryKind == .memo {
                title = idea?.title ?? ""
                remainder = text
            } else if let newline = text.firstIndex(where: \.isNewline) {
                title = String(text[..<newline])
                separator = String(text[newline])
                remainder = String(text[text.index(after: newline)...])
            } else {
                title = text
                remainder = nil
            }
        }

        var text: String {
            original?.entryKind == .memo ? remainder ?? "" : title + (remainder.map { separator + $0 } ?? "")
        }
        var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var dirty: Bool {
            text != (original?.text ?? "") || project != original?.projectID
                || (original?.entryKind == .memo && title != (original?.title ?? ""))
        }
    }

    private struct ProjectForm: Identifiable {
        var id: UUID = UUID()
        var existing: ProjectRecord?
        var name = ""
        var color = "terracotta"
    }

    private enum Removal {
        case project(ProjectDeletion), purgeProject(UUID), purgeIdea(UUID), emptyTrash

        var title: String {
            switch self {
            case .project: "将项目移入回收站？"
            case .purgeProject: "彻底删除项目及其念头？"
            case .purgeIdea: "彻底删除这个念头？"
            case .emptyTrash: "清空项目回收站？"
            }
        }
    }

    private var project: ProjectRecord? { repository.projects.first { $0.id == section.projectID } }
    private var current: IdeaRecord? { repository.ideas.first { $0.id == selected } }
    private var active: [IdeaRecord] { repository.activeIdeas(in: section.projectID) }
    private var deleted: [IdeaRecord] {
        if let id = section.projectID { return repository.deletedIdeas(in: id) }
        return repository.ideas.filter { $0.projectID == nil && $0.deletedAt != nil }
    }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 165, ideal: 187, max: 260)
        } content: {
            collection.navigationSplitViewColumnWidth(min: 200, ideal: 249, max: 340)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .tint(Self.accent)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新建念头", systemImage: "plus", action: newIdea)
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("mac-new-idea")
            }
        }
        .sheet(isPresented: $showsSync) { SyncSettingsView(sync: sync).frame(width: 495, height: 480) }
        .sheet(item: $projectForm) { form in
            ProjectEditor(form: form) { name, color in
                if let existing = form.existing { try repository.updateProject(existing.id, name: name, colorToken: color) }
                else {
                    let new = try repository.createProject(name: name, colorToken: color)
                    open(.project(new.id))
                }
                projectForm = nil
            }
        }
        .alert(removal?.title ?? "删除", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { removal in
            Button("删除", role: .destructive) { applyRemoval(removal) }
            Button("取消", role: .cancel) {}
        } message: { removal in
            if case .project(let request) = removal { Text(request.message) }
            else { Text("此操作无法恢复。") }
        }
        .alert("小念头", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
        .task {
            sync.load()
            if selected == nil { selected = active.first?.id }
        }
        .task(id: copiedAt) {
            guard let copiedAt else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled && self.copiedAt == copiedAt { self.copiedAt = nil }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List {
                location(.inbox, title: "未归类", symbol: "tray", count: repository.activeIdeas(in: nil).count)
                SwiftUI.Section {
                    ForEach(repository.projects) { project in
                        location(.project(project.id), title: project.name, symbol: "circle.fill",
                                 count: repository.activeIdeas(in: project.id).count, color: projectColor(project.colorToken))
                    }
                } header: {
                    HStack {
                        Text("项目")
                        Spacer()
                        Button("新建项目", systemImage: "plus") { projectForm = ProjectForm() }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                location(.trash, title: "项目回收站", symbol: "trash", count: repository.deletedProjects.count)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            Divider()
            Button { showsSync = true } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: sync.lastSync == nil ? "iphone" : "iphone.and.arrow.forward")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sync.paired ? sync.state : "连接 iPhone")
                        if let last = sync.lastSync {
                            Text("最近同步 \(last.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !sync.conflicts.isEmpty {
                            Text("\(sync.conflicts.count) 条冲突待处理").font(.caption).foregroundStyle(Self.accent)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .padding(12)
            }
            .buttonStyle(.plain).accessibilityIdentifier("mac-sync-settings")
        }
        .background(listPaper)
    }

    private func location(_ target: Section, title: String, symbol: String, count: Int,
                          color: Color = .secondary) -> some View {
        Button {
            open(target)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                Text(count.formatted()).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(section == target ? Self.accent.opacity(0.15) : Color.clear)
        .accessibilityIdentifier(target.projectID.map { "mac-project-\($0.uuidString)" }
                                 ?? (target == .trash ? "mac-project-trash" : "mac-inbox"))
        .accessibilityAddTraits(section == target ? .isSelected : [])
    }

    private var collection: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(project?.name ?? (section == .trash ? "项目回收站" : "未归类"))
                        .font(.title2.weight(.semibold))
                    Text(section == .trash ? "\(repository.deletedProjects.count) 个项目" : "\(active.count) 条念头")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let project {
                    Menu("复制项目", systemImage: "doc.on.doc") {
                        Button("全部，包括已删除") { copy(repository.copyContent(for: project, scope: .all).text) }
                        Button("项目名和有效念头") { copy(repository.copyContent(for: project, scope: .active).text) }
                    }
                    .fixedSize().accessibilityIdentifier("mac-copy-project")
                }
            }
            .padding(13)
            Divider()
            if section == .trash { trashList }
            else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            if !showsDeleted {
                                ForEach(drafts.values.filter { $0.original == nil && $0.project == section.projectID }.sorted {
                                    $0.id.uuidString < $1.id.uuidString
                                }, id: \.id) { draft in
                                    Button {
                                        selected = draft.id
                                    } label: {
                                        Label(draft.title.isEmpty ? "未保存的念头" : draft.title, systemImage: "pencil")
                                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain).padding(9)
                                    .background(selected == draft.id ? Self.accent.opacity(0.16) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            ForEach(showsDeleted ? deleted : active) { idea in
                                HStack {
                                    if idea.entryKind == .todo && idea.deletedAt == nil && (!idea.isRoutine || idea.scheduled(on: .now)) {
                                        let checked = idea.marked(on: .now)
                                        Button {
                                            perform { try repository.toggleDone(idea) }
                                        } label: {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .frame(width: 44, height: 44)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(checked ? "取消完成" : "标为完成")
                                    }
                                    ideaRow(idea)
                                }.id(idea.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: lastSave, initial: true) { _, id in
                        guard let id else { return }
                        scroll.scrollTo(id, anchor: .top)
                        lastSave = nil
                    }
                }
                if !deleted.isEmpty {
                    Button {
                        showsDeleted.toggle()
                        selected = (showsDeleted ? deleted : active).first?.id
                    } label: {
                        Label(showsDeleted ? "返回念头" : "已删除 \(deleted.count)",
                              systemImage: showsDeleted ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
            }
        }
        .background(listPaper)
        .toolbar {
            if let project {
                ToolbarItem {
                    Menu("项目操作", systemImage: "ellipsis") {
                        Button("编辑项目") {
                            projectForm = ProjectForm(existing: project, name: project.name, color: project.colorToken)
                        }
                        Button("移入回收站", role: .destructive) {
                            if let request = repository.deletionRequest(for: project.id) { removal = .project(request) }
                        }
                    }.labelStyle(.iconOnly)
                }
            }
        }
    }

    private func ideaRow(_ idea: IdeaRecord) -> some View {
        let lines = ((idea.isWaiting ? "［等等］" : "") + idea.listTitle).split(separator: "\n", maxSplits: 1)
        return Button { selected = idea.id } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(lines.first.map(String.init) ?? idea.text).font(.headline).lineLimit(1)
                if lines.count == 2 { Text(String(lines[1])).lineLimit(1).foregroundStyle(.secondary) }
                Text(idea.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .background(selected == idea.id ? Self.accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == idea.id ? .isSelected : [])
        .accessibilityIdentifier("mac-idea-row")
        .contextMenu {
            Button("复制念头") { copy(idea.text) }
            if idea.deletedAt == nil {
                if section.projectID != nil {
                    Button("上移一位") { reorder(idea, offset: -1) }
                    Button("下移一位") { reorder(idea, offset: 1) }
                }
                if idea.isRoutine, let fixed = idea.fixed {
                    Button(fixed.enabled ? "暂停固定待办" : "启用固定待办") {
                        perform { try repository.setFixedEnabled(idea, !fixed.enabled) }
                    }
                }
                if idea.projectID != nil && idea.entryKind == .idea {
                    Button(idea.isWaiting ? "移回念头" : "移入等等") {
                        perform { _ = try repository.setWaiting(idea, waiting: !idea.isWaiting) }
                    }
                }
                Button("移到已删除", role: .destructive) { perform { try repository.softDeleteIdea(idea.id) } }
            } else {
                Button("恢复念头") { perform { try repository.restoreIdea(idea.id) } }
                if idea.projectID != nil { Button("彻底删除", role: .destructive) { removal = .purgeIdea(idea.id) } }
            }
        }
    }

    private var trashList: some View {
        List {
            ForEach(repository.deletedProjects) { project in
                VStack(alignment: .leading, spacing: 6) {
                    let items = repository.activeIdeas(in: project.id) + repository.deletedIdeas(in: project.id)
                    if items.isEmpty {
                        Text(project.name).font(.headline)
                    } else {
                        DisclosureGroup {
                            ForEach(items) { item in
                                let prefix = item.deletedAt != nil ? "［已删除］" : (item.isWaiting ? "［等等］" : "")
                                Text(prefix + item.fullText).textSelection(.enabled).padding(.vertical, 4)
                            }
                        } label: {
                            Text("\(project.name) · \(items.count)").font(.headline)
                        }
                    }
                    HStack {
                        Button("恢复") { perform { try repository.restoreProject(project.id); open(.project(project.id)) } }
                        Button("彻底删除", role: .destructive) { removal = .purgeProject(project.id) }
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 5)
            }
            if !repository.deletedProjects.isEmpty {
                Button("清空回收站", role: .destructive) { removal = .emptyTrash }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let selected, let draft = drafts[selected] ?? current.map({ Draft(id: selected, idea: $0, project: $0.projectID) }) {
            edit(draft).id(selected)
        } else {
            ContentUnavailableView(section == .trash ? "项目回收站" : "在这里接着写", systemImage: "square.and.pencil",
                                   description: Text(section == .trash ? "恢复项目后可继续编辑其中的念头。" : "选一条已有念头，或新建一条。"))
        }
    }

    /// 草稿留在窗口。远端更新发生时，下次保存会比较打开时的原文。
    private func edit(_ draft: Draft) -> some View {
        let deleted = current?.deletedAt != nil && !draft.dirty
        return VStack(spacing: 0) {
            HStack {
                Picker("归属项目", selection: binding(draft, \.project)) {
                    Text("未归类").tag(nil as UUID?)
                    ForEach(repository.projects) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden().frame(maxWidth: 165).disabled(deleted || draft.original?.isRoutine == true)
                Spacer()
                Button("复制念头", systemImage: "doc.on.doc") { copy(draft.text) }
                    .disabled(draft.isBlank).accessibilityIdentifier("mac-copy-idea")
                if let current {
                    Menu("念头操作", systemImage: "ellipsis") {
                        if current.deletedAt == nil {
                            if current.projectID != nil {
                                Button("上移一位") { reorder(current, offset: -1) }
                                Button("下移一位") { reorder(current, offset: 1) }
                            }
                            Button("移到已删除", role: .destructive) { perform { try repository.softDeleteIdea(current.id) } }
                        } else {
                            Button("恢复念头") { perform { try repository.restoreIdea(current.id) } }
                        }
                    }
                    .labelStyle(.iconOnly).fixedSize()
                }
            }
            .padding(13)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                TextField("写下一句念头…", text: binding(draft, \.title))
                    .font(.system(size: 27, weight: .semibold)).textFieldStyle(.plain)
                    .accessibilityIdentifier("mac-idea-title")
                    .disabled(deleted)
                if let original = draft.original {
                    Text(original.createdAt.formatted(date: .abbreviated, time: .shortened)
                         + (original.source == .speech ? " · 语音记录" : " · 文字记录"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextEditor(text: Binding(get: { drafts[draft.id]?.remainder ?? draft.remainder ?? "" }, set: { value in
                    var updated = drafts[draft.id] ?? draft
                    updated.remainder = value.isEmpty && draft.remainder == nil ? nil : value
                    drafts[draft.id] = updated
                }))
                .font(.body).lineSpacing(7).scrollContentBackground(.hidden)
                .accessibilityLabel("念头正文").accessibilityIdentifier("mac-idea-body")
                .disabled(deleted)
            }
            .padding(.horizontal, 24).padding(.vertical, 19)
            Divider()
            HStack {
                Text(copiedAt != nil ? "已复制" : deleted ? "已删除" : draft.dirty ? "有未保存的修改" : draft.original == nil ? "新念头" : "已保存")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if deleted, let current {
                    Button("恢复念头") { perform { try repository.restoreIdea(current.id) } }
                } else {
                    Button(draft.original == nil ? "保存念头" : "保存修改") { save(draft) }
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.borderedProminent).disabled(draft.isBlank || !draft.dirty)
                        .accessibilityIdentifier("mac-save-idea")
                }
            }
            .padding(13)
        }
        .background(paper)
    }

    private func binding<Value>(_ draft: Draft, _ key: WritableKeyPath<Draft, Value>) -> Binding<Value> {
        Binding(get: { (drafts[draft.id] ?? draft)[keyPath: key] }, set: { value in
            var updated = drafts[draft.id] ?? draft
            updated[keyPath: key] = value
            drafts[draft.id] = updated
        })
    }

    private func open(_ target: Section) {
        section = target
        showsDeleted = false
        selected = target == .trash ? nil : repository.activeIdeas(in: target.projectID).first?.id
    }

    private func newIdea() {
        if section == .trash { open(.inbox) }
        let draft = Draft(idea: nil, project: section.projectID)
        drafts[draft.id] = draft
        selected = draft.id
        showsDeleted = false
    }

    private func save(_ draft: Draft) {
        perform {
            let earlierConflicts = sync.conflicts.count
            if let original = draft.original {
                if original.entryKind == .memo {
                    try repository.saveMemo(original, title: draft.title, text: draft.text, projectID: draft.project)
                } else {
                    try repository.saveEditedIdea(original, text: draft.text, projectID: draft.project, host: true)
                }
            } else {
                try repository.createIdea(text: draft.text, source: .typed, projectID: draft.project, id: draft.id)
            }
            drafts.removeValue(forKey: draft.id)
            if let saved = repository.ideas.first(where: { $0.id == draft.id }) {
                section = saved.projectID.map(Section.project) ?? .inbox
                if draft.original == nil { lastSave = saved.id }
            }
            sync.refreshStatus()
            if sync.conflicts.count > earlierConflicts { showsSync = true }
        }
    }

    private func reorder(_ idea: IdeaRecord, offset: Int) {
        guard let projectID = idea.projectID else { return }
        let records = repository.activeIdeas(in: projectID)
        var order = records.map(\.id)
        guard let index = order.firstIndex(of: idea.id), order.indices.contains(index + offset),
              records[index + offset].isWaiting == idea.isWaiting else { return }
        order.swapAt(index, index + offset)
        perform { try repository.reorderIdeas(order, in: projectID) }
    }

    private func applyRemoval(_ request: Removal) {
        perform {
            switch request {
            case .project(let request): try repository.deleteProject(request); open(.inbox)
            case .purgeProject(let id): try repository.permanentlyDeleteProject(id)
            case .purgeIdea(let id): try repository.permanentlyDeleteIdea(id)
            case .emptyTrash: try repository.emptyProjectTrash()
            }
        }
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        perform { try copyText(text); copiedAt = Date() }
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() } catch { message = error.localizedDescription }
    }

    private func projectColor(_ token: String) -> Color {
        switch token {
        case "sage": Color(red: 0.55, green: 0.61, blue: 0.56)
        case "slate": Color(red: 0.48, green: 0.55, blue: 0.60)
        case "taupe": Color(red: 0.72, green: 0.66, blue: 0.60)
        case "sand": Color(red: 0.80, green: 0.76, blue: 0.70)
        case "clay", "softTerracotta": Color(red: 0.77, green: 0.54, blue: 0.43)
        default: Self.accent
        }
    }

    private struct ProjectEditor: View {
        @State var form: ProjectForm
        let save: (String, String) throws -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var error: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 15) {
                Text(form.existing == nil ? "新建项目" : "编辑项目").font(.headline)
                TextField("项目名称", text: $form.name).textFieldStyle(.roundedBorder)
                Picker("颜色", selection: $form.color) {
                    Text("陶土").tag("terracotta")
                    Text("浅陶土").tag("softTerracotta")
                    Text("黏土").tag("clay")
                    Text("灰褐").tag("taupe")
                    Text("鼠尾草").tag("sage")
                    Text("石板蓝").tag("slate")
                    if form.existing?.colorToken == "sand" { Text("沙色").tag("sand") }
                }
                if let error { Text(error).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("保存") {
                        do { try save(form.name, form.color) } catch { self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction).disabled(form.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(21).frame(width: 350)
        }
    }
}
