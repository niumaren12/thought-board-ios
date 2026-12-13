import SwiftUI

/// 搜索页持有自己的输入与焦点，编辑结果仍由首页的现有编辑流程负责。
struct IdeaSearchView: View {
    let repository: BoardRepository
    let onOpenIdea: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(BoardAppearance.self) private var appearance
    @State private var noMatchHint = ""
    @State private var query = ""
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
            results
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .background(appearance.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { queryFocused = true }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Cosmos.accessibleInk)
                .accessibilityHidden(true)
            TextField("搜索念头", text: $query)
                .font(.body)
                .foregroundStyle(Cosmos.ink)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($queryFocused)
                .onSubmit { queryFocused = false }
                .accessibilityLabel("搜索关键词")
                .accessibilityIdentifier("search-query")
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
        let matches = repository.searchIdeas(query)
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emptyState("输入关键词搜索念头")
        } else if matches.isEmpty {
            VStack(spacing: 8) {
                Text("没找到相关念头").font(.headline)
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
                    Text(matches.allSatisfy { $0.entryKind == .idea } ? "念头 · \(matches.count)" : "结果 · \(matches.count)").font(.footnote.bold()).foregroundStyle(Cosmos.ink)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(Cosmos.color(appearance.palette.colors.tints[0]), in: Capsule())
                        .accessibilityIdentifier("search-count")
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, idea in
                        let project = idea.projectID.flatMap { projectNames[$0] } ?? "未归类"
                        let prefix = idea.entryKind == .todo ? "待办 · " : (idea.entryKind == .memo ? "备忘录 · " : "")
                        result(idea, index: index, project: prefix + project)
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Cosmos.accessibleInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 20)
    }

    /// 使用正文开头作为摘要，辅助功能朗读项目和日期。
    private func result(_ idea: IdeaRecord, index: Int, project: String) -> some View {
        let excerpt = String(idea.fullText.prefix(140))
        let summary = excerpt == idea.fullText ? excerpt : excerpt + "…"
        let date = idea.createdAt.formatted(date: .abbreviated, time: .omitted)
        return Button {
            queryFocused = false
            onOpenIdea(idea.id)
        } label: {
            IdeaSummary(idea: idea, index: index, project: project)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(summary)，\(project)，\(date)")
        .accessibilityIdentifier("search-result")
    }
}
