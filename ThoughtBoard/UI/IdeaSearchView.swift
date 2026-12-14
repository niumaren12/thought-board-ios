import SwiftUI

/// 搜索页持有自己的输入与焦点，编辑结果仍由首页的现有编辑流程负责。
struct IdeaSearchView: View {
    let repository: BoardRepository
    let onOpenProject: (UUID) -> Void
    let onOpenIdea: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(BoardAppearance.self) private var appearance
    @State private var noMatchHint = ""
    @State private var query = ""
    @State private var filter = "全部"
    @State private var history: [String] = []
    @State private var notice: String?
    @State private var focusedOnce = false
    private var historyKey: String {
        "board.searchHistory." + (ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"] ?? "local")
    }

    /// 只在提交搜索或选中结果时记住关键词，不存中间拼音。
    private func remember() {
        let word = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, word.count <= 80 else { return }
        history = Array(([word] + history.filter { $0 != word }).prefix(8))
        UserDefaults.standard.set(history, forKey: historyKey)
    }
    @FocusState private var queryFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                searchField
                Button {
                    queryFocused = false
                    dismiss()
                } label: {
                    Text("取消").foregroundStyle(Cosmos.ink)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("返回首页")
                .accessibilityIdentifier("search-back")
            }
            Picker("搜索范围", selection: $filter) {
                ForEach(["全部", "念头", "待办", "备忘录", "项目"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("search-filter")
            if let notice { Text(notice).font(.footnote).foregroundStyle(Cosmos.secondary) }
            results
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .background(appearance.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard !focusedOnce else { return }
            history = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
            // 等页面进入导航栈，避免首页收起键盘的动作覆盖搜索页的首次聚焦。
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            focusedOnce = true
            queryFocused = true
        }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { notice = nil }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Cosmos.accessibleInk)
                .accessibilityHidden(true)
            TextField("搜索", text: $query)
                .font(.body)
                .foregroundStyle(Cosmos.ink)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($queryFocused)
                .onSubmit { remember(); queryFocused = false }
                .accessibilityLabel("搜索关键词")
                .accessibilityIdentifier("search-query")
            if !query.isEmpty {
                Button { query = ""; queryFocused = true } label: {
                    Image(systemName: "xmark").font(.footnote).frame(width: 44, height: 44)
                }
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 46)
        .background(Cosmos.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Cosmos.line)
        }
    }

    @ViewBuilder
    private var results: some View {
        let matches = repository.searchIdeas(query).filter { idea in
            filter == "全部" || (filter == "念头" && idea.entryKind == .idea)
                || (filter == "待办" && idea.entryKind == .todo) || (filter == "备忘录" && idea.entryKind == .memo)
        }
        let projects = ["全部", "项目"].contains(filter) ? repository.searchProjects(query) : []
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if history.isEmpty {
                emptyState("搜项目、念头、待办和备忘录")
            } else {
                HStack {
                    Text("最近搜索").font(.subheadline)
                    Spacer()
                    Button("清除") {
                        history.removeAll()
                        UserDefaults.standard.removeObject(forKey: historyKey)
                    }.frame(minHeight: 44).accessibilityLabel("清除最近搜索")
                }
                ScrollView {
                    ForEach(history, id: \.self) { term in
                        Button { query = term } label: {
                            Label(term, systemImage: "clock").lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                }
            }
        } else if matches.isEmpty && projects.isEmpty {
            VStack(spacing: 8) {
                Text("没有找到相关内容").font(.headline)
                if appearance.playful { Text(noMatchHint).font(.subheadline).foregroundStyle(Cosmos.secondary) }
                Spacer()
            }
            .padding(.top, 20)
            .task { noMatchHint = appearance.phrase(.searchEmpty) }
        } else {
            let projectNames = Dictionary(repository.projects.lazy.map { ($0.id, $0.name) },
                                          uniquingKeysWith: { first, _ in first })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text("结果 · \(matches.count + projects.count)").font(.footnote.bold()).foregroundStyle(Cosmos.ink)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(Cosmos.color(appearance.palette.colors.tints[0]), in: Capsule())
                        .accessibilityIdentifier("search-count")
                    let grouped = Dictionary(grouping: repository.allActiveIdeas.filter { $0.entryKind == .idea }, by: \.projectID)
                    ForEach(projects) { project in
                        let notes = grouped[project.id] ?? []
                        let waiting = notes.filter(\.isWaiting).count
                        Button { remember(); onOpenProject(project.id) } label: {
                            resultCard(project.name, icon: "folder", tint: 0xDDEBFD,
                                       detail: "项目 · \(notes.count - waiting) 条念头，\(waiting) 条等等")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("项目，\(project.name)")
                        .accessibilityIdentifier("search-project")
                    }
                    ForEach(matches) { idea in
                        let project = idea.projectID.flatMap { projectNames[$0] } ?? "未归类"
                        let prefix = idea.entryKind == .todo ? "待办 · " : (idea.entryKind == .memo ? "备忘录 · " : "")
                        VStack(alignment: .trailing, spacing: 0) {
                            result(idea, project: prefix + project)
                            HStack {
                                Button("复制") {
                                    remember()
                                    UIPasteboard.general.string = idea.fullText
                                    notice = "已复制"
                                }.frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("search-copy")
                                if !idea.isRoutine {
                                    Menu("归类") {
                                        if idea.projectID != nil {
                                            Button("未归类") { move(idea, to: nil) }
                                        }
                                        ForEach(repository.projects.filter { $0.id != idea.projectID }) { group in
                                            Button(group.name) { move(idea, to: group.id) }
                                        }
                                    }
                                    .disabled(repository.projects.isEmpty)
                                    .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("search-move")
                                }
                            }.padding(.trailing, 12).font(.footnote).foregroundStyle(Cosmos.secondary)
                        }.background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 17))
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func move(_ item: IdeaRecord, to project: UUID?) {
        do {
            try repository.moveSearchResult(item, to: project)
            remember()
            notice = "已更新归属"
        } catch { notice = error.localizedDescription }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Cosmos.accessibleInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 20)
    }

    /// 使用正文开头作为摘要，辅助功能朗读项目和日期。
    private func result(_ idea: IdeaRecord, project: String) -> some View {
        let excerpt = String(idea.fullText.prefix(140))
        let summary = excerpt == idea.fullText ? excerpt : excerpt + "…"
        let date = idea.createdAt.formatted(date: .abbreviated, time: .omitted)
        return Button {
            queryFocused = false
            remember()
            onOpenIdea(idea.id)
        } label: {
            switch idea.entryKind {
            case .idea: resultCard(idea.fullText, icon: "bubble.left", tint: 0xEDE6FC, detail: "\(project) · \(date)")
            case .todo: resultCard(idea.fullText, icon: "checkmark", tint: 0xFCE7DE, detail: "\(project) · \(date)")
            case .memo: resultCard(idea.fullText, icon: "doc.text", tint: 0xD9F0E9, detail: "\(project) · \(date)")
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(summary)，\(project)，\(date)")
        .accessibilityIdentifier("search-result")
    }

    /// 正文命中较靠后时，让摘要从关键词前开始，保留原有字符宽度和大小写。
    private func highlighted(_ text: String) -> Text {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = keyword.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let range = words.compactMap({ text.range(of: $0, options: BoardRepository.searchOptions) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
            return Text(text)
        }
        let start = text.index(range.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
        let excerpt = String(text[start...].prefix(260))
        var value = AttributedString(excerpt)
        if let hit = value.range(of: String(text[range])) {
            value[hit].backgroundColor = Cosmos.color(0xFFF0B6)
        }
        return Text(value)
    }

    private func resultCard(_ text: String, icon: String, tint: UInt32, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 34, height: 34).background(Cosmos.color(tint), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                highlighted(text).font(.body).lineLimit(2)
                Text(detail).font(.footnote).foregroundStyle(Cosmos.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Cosmos.secondary)
        }
        .foregroundStyle(Cosmos.ink).padding(14)
        .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 17))
    }
}
