import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct BoardExportSnapshot: Encodable {
    private struct Settings: Encodable {
        let driftEnabled: Bool
    }

    let schemaVersion = 2
    let exportedAt: Date
    let projects: [ProjectRecord]
    let ideas: [IdeaRecord]
    private let settings: Settings

    /// 记录导出时已经提交的模型快照，存入当前漂浮设置。
    init(exportedAt: Date, projects: [ProjectRecord], ideas: [IdeaRecord], driftEnabled: Bool) {
        self.exportedAt = exportedAt
        self.projects = projects
        self.ideas = ideas
        settings = Settings(driftEnabled: driftEnabled)
    }

    /// 用 ISO 8601 UTC 序列化日期，保留亚秒信息。
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let utc = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
            try container.encode(utc.format(date))
        }
        return try encoder.encode(self)
    }
}

struct BoardExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    /// 将生成的 JSON 交给系统文件导出器。
    init(data: Data) {
        self.data = data
    }

    /// 满足系统文档协议，编辑界面没有导入入口。
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    /// 让系统负责保存到用户选择的位置，应用不额外创建常驻导出副本。
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
