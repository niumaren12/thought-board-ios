import Foundation

extension IdeaRecord {
    /// 空标题只在展示和转待办时借用正文首行，保留原始内容。
    var memoTitle: String {
        if let title, !title.isEmpty { return title }
        guard let line = text.split(whereSeparator: \.isNewline).first else { return "未命名备忘录" }
        return String(line.prefix(80))
    }

    var fullText: String {
        guard entryKind == .memo, let title, !title.isEmpty else { return text }
        return title + "\n" + text
    }
}

/// 预览和确认使用同一份冻结的正文，时间相同以记录标识决定次序。
struct MemoPreview: Identifiable {
    let id = UUID()
    let sources: [IdeaRecord]
    let text: String
    let projectID: UUID?

    init(_ selection: [IdeaRecord]) throws {
        guard selection.count >= 2, Set(selection.map(\.id)).count == selection.count,
              selection.allSatisfy({ $0.entryKind == .idea && $0.deletedAt == nil }) else {
            throw BoardRepositoryError.invalidIdeaState
        }
        sources = selection.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        text = sources.map(\.text).joined(separator: "\n")
        projectID = Set(selection.map(\.projectID)).count == 1 ? selection.first?.projectID : nil
    }
}

struct MemoMergeUndo {
    let memo: IdeaRecord
    let before: [IdeaRecord]
    let after: [IdeaRecord]
}
