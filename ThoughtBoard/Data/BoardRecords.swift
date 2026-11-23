import Foundation
import SwiftData

enum IdeaSource: String, Codable, Sendable {
    case typed
    case speech
}

struct IdeaRecord: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let text: String
    let originalText: String?
    let source: IdeaSource
    let projectID: UUID?
    let deletedAt: Date?
    let createdAt: Date
    let updatedAt: Date
}

struct ProjectRecord: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let name: String
    let colorToken: String
    let createdAt: Date
    let updatedAt: Date
}

@Model
final class StoredIdea {
    @Attribute(.unique) var id: UUID
    var text: String
    var originalText: String?
    var sourceRaw: String
    var projectID: UUID?
    var deletedAt: Date? = nil
    var createdAt: Date
    var updatedAt: Date

    /// 借用同一份快照创建记录或恢复画布撤销项，保留原标识和时间。
    init(_ record: IdeaRecord) {
        id = record.id
        text = record.text
        originalText = record.originalText
        sourceRaw = record.source.rawValue
        projectID = record.projectID
        deletedAt = record.deletedAt
        createdAt = record.createdAt
        updatedAt = record.updatedAt
    }

    /// 视图和布局计算只接收不可变值，不持有跨上下文的 SwiftData 对象。
    var record: IdeaRecord {
        IdeaRecord(
            id: id, text: text, originalText: originalText,
            source: IdeaSource(rawValue: sourceRaw) ?? .typed,
            projectID: projectID, deletedAt: deletedAt,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}

@Model
final class StoredProject {
    @Attribute(.unique) var id: UUID
    var name: String
    var colorToken: String
    var createdAt: Date
    var updatedAt: Date

    /// 新项目使用独立标识，同名项目允许并存。
    init(name: String, colorToken: String, now: Date) {
        id = UUID()
        self.name = name
        self.colorToken = colorToken
        createdAt = now
        updatedAt = now
    }

    /// 把受托管模型转换为视图可安全持有的值。
    var record: ProjectRecord {
        ProjectRecord(
            id: id, name: name, colorToken: colorToken,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }
}
