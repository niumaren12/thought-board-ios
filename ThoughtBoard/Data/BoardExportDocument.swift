import Foundation

/// 导出和旧版校验不依赖界面框架，文件选择器在 Platform 中。
struct BoardExportSnapshot: Codable {
    private struct Settings: Codable {
        let driftEnabled: Bool
    }

    let schemaVersion: Int
    let exportedAt: Date
    let projects: [ProjectRecord]
    let ideas: [IdeaRecord]
    private let settings: Settings

    /// 记录导出时已经提交的模型快照，存入当前漂浮设置。
    init(exportedAt: Date, projects: [ProjectRecord], ideas: [IdeaRecord], driftEnabled: Bool) {
        schemaVersion = 6
        self.exportedAt = exportedAt
        self.projects = projects
        self.ideas = ideas
        settings = Settings(driftEnabled: driftEnabled)
    }

    /// 仅校验备份，不向当前数据库写入。
    static func read(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom {
            let value = try $0.singleValueContainer().decode(String.self)
            return try Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt).parse(value)
        }
        let result = try decoder.decode(Self.self, from: data)
        guard (2...6).contains(result.schemaVersion) else { throw BoardSyncError.wrongVersion }
        try BoardSyncSnapshot(ideas: result.ideas, projects: result.projects).validate()
        return result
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
