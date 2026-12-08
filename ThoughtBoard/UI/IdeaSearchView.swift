import SwiftUI

/// 搜索页持有自己的输入与焦点，编辑结果仍由首页的现有编辑流程负责。
struct IdeaSearchView: View {
    let repository: BoardRepository
    let onOpenIdea: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var queryFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            header
            searchField
            results
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .background(Cosmos.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { queryFocused = true }
    }

    private var header: some View {
        Text("搜索念头")
            .font(CosmosType.font(16, medium: true))
            .foregroundStyle(Cosmos.ink)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 44)
            .overlay(alignment: .leading) {
                RoundControl(icon: "chevron.left", label: "返回首页") {
                    queryFocused = false
                    dismiss()
                }
                .accessibilityIdentifier("search-back")
            }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Cosmos.accessibleInk)
                .accessibilityHidden(true)
            TextField("搜索念头", text: $query)
                .font(CosmosType.font(15))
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
        .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(queryFocused ? Cosmos.accent : Cosmos.line)
        }
    }

    @ViewBuilder
    private var results: some View {
        let matches = repository.searchIdeas(query)
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emptyState("输入关键词搜索念头")
        } else if matches.isEmpty {
            emptyState("没找到相关念头")
        } else {
            let projectNames = Dictionary(repository.projects.lazy.map { ($0.id, $0.name) },
                                          uniquingKeysWith: { first, _ in first })
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(matches) { idea in
                        let project = idea.projectID.flatMap { projectNames[$0] } ?? "未归类"
                        result(idea, project: project)
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(CosmosType.font(13))
            .foregroundStyle(Cosmos.accessibleInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 20)
    }

    /// 使用正文开头作为摘要，辅助功能朗读项目和日期。
    private func result(_ idea: IdeaRecord, project: String) -> some View {
        let excerpt = String(idea.text.prefix(140))
        let summary = excerpt == idea.text ? excerpt : excerpt + "…"
        let date = idea.createdAt.formatted(date: .abbreviated, time: .omitted)
        return Button {
            queryFocused = false
            onOpenIdea(idea.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(summary)
                        .font(CosmosType.font(15))
                        .foregroundStyle(Cosmos.ink)
                        .lineLimit(2)
                    Text("\(project) · \(date)")
                        .font(CosmosType.font(12))
                        .foregroundStyle(Cosmos.accessibleInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11))
                    .foregroundStyle(Cosmos.accessibleInk)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Cosmos.line) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(summary)，\(project)，\(date)")
        .accessibilityIdentifier("search-result")
    }
}
