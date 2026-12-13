import SwiftUI

struct MemoPage: View {
    let repository: BoardRepository
    let notice: Notice?
    let search: () -> Void
    let create: (UUID?) -> Void
    let open: (UUID) -> Void
    let switchPage: (BoardPage) -> Void
    @Environment(BoardAppearance.self) private var appearance
    @State private var projectID: UUID?
    @State private var greeting = ""

    var body: some View {
        let visible = repository.memos.filter { projectID == nil || $0.projectID == projectID }
        VStack(spacing: 12) {
            HStack {
                Text("备忘录").font(.system(size: 30, weight: .bold))
                Spacer()
                RoundControl(icon: "magnifyingglass", label: "搜索备忘录", size: 44, action: search)
                    .accessibilityIdentifier("memo-search")
                RoundControl(icon: "plus", label: "新建备忘录", size: 44) { create(projectID) }
                    .accessibilityIdentifier("memo-new")
            }.padding(.horizontal, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !greeting.isEmpty { Text(greeting).font(.subheadline).foregroundStyle(Cosmos.secondary) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            chip("全部 · \(repository.memos.count)", id: nil)
                            ForEach(repository.projects) { item in chip(item.name, id: item.id) }
                        }
                    }
                    if visible.isEmpty {
                        Text(projectID == nil ? "还没有备忘录" : "这个项目还没有备忘录")
                            .font(.subheadline).foregroundStyle(Cosmos.secondary).padding(.vertical, 18)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, memo in
                            card(memo, index: index)
                        }
                    }
                }.padding(.horizontal, 22)
            }
            if let notice { QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action) }
            BoardTabs(page: .memos, switchPage: switchPage)
        }
        .padding(.top, 8).foregroundStyle(Cosmos.ink)
        .onAppear { greeting = appearance.phrase(.memosEmpty) }
        .onChange(of: repository.projects.map(\.id)) { _, ids in
            if let projectID, !ids.contains(projectID) { self.projectID = nil }
        }
    }

    private func chip(_ name: String, id: UUID?) -> some View {
        Button { projectID = id } label: {
            Text(name).font(.subheadline.weight(projectID == id ? .semibold : .regular))
                .padding(.horizontal, 14).frame(minHeight: 30)
                .background(projectID == id ? Cosmos.color(appearance.palette.colors.tints[0]) : Cosmos.color(0xF1F0EE), in: Capsule())
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(projectID == id ? .isSelected : [])
    }

    private func card(_ memo: IdeaRecord, index: Int) -> some View {
        let colors = appearance.palette.colors.tints + [UInt32(0xE3EEFD)]
        return Button { open(memo.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(memo.memoTitle).font(.headline).lineLimit(2)
                Text(String(memo.text.prefix(160))).font(.subheadline).lineSpacing(3)
                    .foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText)).lineLimit(3)
                Spacer(minLength: 12)
                Text(memo.updatedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
            }
            .multilineTextAlignment(.leading).padding(15)
            .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
            .background(Cosmos.color(colors[(index + 1) % colors.count]), in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain).accessibilityIdentifier("memo-card")
    }
}

/// 编辑器保留用户输入和最后一次成功的快照。失败或外部变化均不关闭。
struct MemoEditor: View {
    let repository: BoardRepository
    let close: () -> Void
    let onNotice: (String, (() -> Void)?) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(BoardAppearance.self) private var appearance
    @State private var original: IdeaRecord?
    @State private var title: String
    @State private var text: String
    @State private var project: UUID?
    @State private var failure: String?
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var task: TodoRequest?
    @State private var combining = false
    @State private var movedFrom: IdeaRecord?
    @FocusState private var editing: Bool

    init(repository: BoardRepository, original: IdeaRecord?, projectID: UUID?, close: @escaping () -> Void,
         onNotice: @escaping (String, (() -> Void)?) -> Void) {
        self.repository = repository
        self.close = close
        self.onNotice = onNotice
        _original = State(initialValue: original)
        _title = State(initialValue: original?.title ?? "")
        _text = State(initialValue: original?.text ?? "")
        _project = State(initialValue: original?.projectID ?? projectID)
    }

    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var changed: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines) != (original?.title ?? "")
            || text != (original?.text ?? "") || (original != nil && project != original?.projectID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RoundControl(icon: "chevron.left", label: "返回备忘录", size: 44) {
                    if !changed || save() { close() } else { confirmDiscard = true }
                }
                Spacer()
                if isNewAndEmpty {
                    Button("合并念头") { combining = true }.frame(minHeight: 44)
                        .accessibilityIdentifier("memo-pick")
                }
                Button("完成") { if !changed || save() { close() } }
                    .font(.headline).frame(minWidth: 44, minHeight: 44).disabled(blank)
                    .accessibilityIdentifier("memo-done")
            }
            TextField("标题", text: $title, axis: .vertical).font(.title.bold()).lineLimit(1...3)
                .accessibilityIdentifier("memo-title")
            if let original {
                Text(detail(original)).font(.caption).foregroundStyle(Cosmos.secondary)
                    .accessibilityIdentifier("memo-details")
            }
            TextEditor(text: $text).focused($editing).font(.body).lineSpacing(6)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("在这里继续写…").foregroundStyle(Cosmos.secondary)
                            .padding(.vertical, 8).padding(.horizontal, 5).allowsHitTesting(false)
                    }
                }.accessibilityLabel("备忘录正文").accessibilityIdentifier("memo-text")
            if let failure {
                HStack {
                    Text(failure).font(.footnote).foregroundStyle(Cosmos.danger)
                    if !blank {
                        Button("重试") { _ = save() }.frame(minWidth: 44, minHeight: 44)
                        Button("另存一份") { if save(copy: true) { close() } }.frame(minHeight: 44)
                    }
                }
            }
            if let movedFrom {
                Button("撤销归类") { move(to: movedFrom.projectID, undoing: true) }.frame(minHeight: 44)
            }
            tools
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .background(appearance.background.ignoresSafeArea()).tint(appearance.accent)
        .interactiveDismissDisabled(changed)
        .task(id: [title, text]) {
            guard changed && !blank else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            if !Task.isCancelled && changed { _ = save() }
        }
        .onChange(of: phase) { _, phase in
            if phase != .active && changed && !blank { _ = save() }
        }
        .alert("放弃未保存的修改？", isPresented: $confirmDiscard) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive, action: close)
        }
        .alert("删除这条备忘录？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移入回收站", role: .destructive, action: delete)
        }
        .sheet(item: $task) { request in
            TodoSheet(request: request, repository: repository, close: { task = nil }) { action in
                task = nil
                close()
                onNotice("已新增待办，保留原备忘录。") {
                    do { try repository.undoSchedule(action) } catch { onNotice(error.localizedDescription, nil) }
                }
            }
        }
        .sheet(isPresented: $combining) {
            MemoSourcePicker(repository: repository) { undo in
                combining = false
                close()
                notifyMerge(repository: repository, undo: undo, onNotice: onNotice)
            }
        }
    }

    private var isNewAndEmpty: Bool { original == nil && text.isEmpty && title.isEmpty }

    private func detail(_ record: IdeaRecord) -> String {
        var label = record.updatedAt.formatted(date: .abbreviated, time: .shortened)
        if let count = record.mergedCount { label += " · 由 \(count) 条念头合并" }
        return label
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Button {
                guard save(), let original else { return }
                editing = false
                var request = TodoRequest([])
                request.seed = original.memoTitle
                request.projectID = original.projectID
                task = request
            } label: { tool("转待办", icon: "checkmark") }.disabled(blank).accessibilityIdentifier("memo-to-todo")
            Menu {
                Button("未归类") { move(to: nil) }
                ForEach(repository.projects) { p in Button(p.name) { move(to: p.id) } }
            } label: {
                tool(repository.projects.first { $0.id == project }?.name ?? "归入项目", icon: "folder")
            }.accessibilityIdentifier("memo-project")
            Button { confirmDelete = true } label: { tool("删除", icon: "trash").foregroundStyle(Cosmos.danger) }
                .disabled(original == nil).accessibilityIdentifier("memo-delete")
        }
        .buttonStyle(.plain).padding(5).background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }

    private func tool(_ name: String, icon: String) -> some View {
        Label(name, systemImage: icon).font(.footnote).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
    }

    @discardableResult private func save(copy: Bool = false) -> Bool {
        do {
            original = try repository.saveMemo(copy ? nil : original, title: title, text: text,
                                               projectID: copy ? nil : project)
            failure = nil
            return true
        } catch { failure = error.localizedDescription; return false }
    }

    private func move(to destination: UUID?, undoing: Bool = false) {
        let old = project
        let previous = original
        project = destination
        if blank && original == nil { return }
        if save() { movedFrom = undoing ? nil : previous } else { project = old }
    }

    private func delete() {
        guard save(), let original else { return }
        do {
            try repository.softDeleteIdea(original.id)
            close()
            onNotice("备忘录已移入回收站。") {
                do { try repository.restoreIdea(original.id) } catch { onNotice(error.localizedDescription, nil) }
            }
        } catch { failure = error.localizedDescription }
    }
}

/// 单独创建备忘录时可从现有念头挑选，整理页复用同一预览。
private struct MemoSourcePicker: View {
    let repository: BoardRepository
    let saved: (MemoMergeUndo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [UUID: IdeaRecord] = [:]
    @State private var preview: MemoPreview?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List(repository.allActiveIdeas.filter { $0.entryKind == .idea }) { idea in
                Button {
                    selection[idea.id] = selection[idea.id] == nil ? idea : nil
                } label: {
                    HStack {
                        Text(idea.text).lineLimit(2)
                        Spacer()
                        Image(systemName: selection[idea.id] == nil ? "circle" : "checkmark.circle.fill")
                    }.frame(minHeight: 44)
                }
            }
            .navigationTitle("选择念头")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("预览") {
                        do { preview = try MemoPreview(Array(selection.values)) }
                        catch { failure = error.localizedDescription }
                    }.disabled(selection.count < 2)
                }
            }
            .safeAreaInset(edge: .bottom) { if let failure { Text(failure) } }
            .sheet(item: $preview) { draft in
                MemoMergeSheet(repository: repository, preview: draft) { change in preview = nil; saved(change) }
            }
        }
    }
}

struct MemoMergeSheet: View {
    let repository: BoardRepository
    let preview: MemoPreview
    let saved: (MemoMergeUndo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("合并 \(preview.sources.count) 条念头").font(.title2.bold())
            TextField("备忘录标题", text: $title).font(.headline).frame(minHeight: 44)
                .accessibilityIdentifier("merge-title")
            ScrollView {
                Text(preview.text).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("merge-preview")
            }
            Text("合并后，原念头移入回收站，可以撤销。").font(.subheadline).foregroundStyle(Cosmos.secondary)
            if let failure { Text(failure).foregroundStyle(Cosmos.danger) }
            SavePill(title: "确认合并", disabled: false, expands: true) {
                do { saved(try repository.mergeMemo(preview, title: title)) }
                catch { failure = error.localizedDescription }
            }.accessibilityIdentifier("merge-confirm")
            Button("取消") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("merge-cancel")
        }.padding(22).presentationDragIndicator(.visible).interactiveDismissDisabled(!title.isEmpty)
    }
}

@MainActor
func notifyMerge(repository: BoardRepository, undo: MemoMergeUndo,
                 onNotice: @escaping (String, (() -> Void)?) -> Void) {
    onNotice("已合并为备忘录。") {
        do { try repository.undoMergeMemo(undo) }
        catch { onNotice("资料已变化，未撤销合并，原念头仍可在回收站查看。", nil) }
    }
}
