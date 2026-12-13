import Foundation
import SwiftData

/// 同步只交换已保存的记录，顺序采用 UUID，便于判断设备是否还有变化。
struct BoardSyncSnapshot: Codable, Equatable, Sendable {
    let ideas: [IdeaRecord]
    let projects: [ProjectRecord]

    init(ideas: [IdeaRecord], projects: [ProjectRecord]) {
        self.ideas = ideas.sorted { $0.id.uuidString < $1.id.uuidString }
        self.projects = projects.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    var isEmpty: Bool { ideas.isEmpty && projects.isEmpty }

    /// 拒绝重复标识或不完整的项目归属，避免部分导入。
    func validate() throws {
        let projectIDs = Set(projects.map(\.id))
        guard projectIDs.count == projects.count, Set(ideas.map(\.id)).count == ideas.count,
              ideas.allSatisfy({ idea in idea.validFixed && (idea.projectID.map(projectIDs.contains) ?? true) && (idea.entryKind != .todo || TodoPlan.date(idea.plannedDate) != nil) }) else {
            throw BoardSyncError.invalidSnapshot
        }
    }
}

enum BoardSyncError: LocalizedError {
    case invalidSnapshot, wrongVersion, outdatedConflict, unavailable, invalidPairing

    var errorDescription: String? {
        switch self {
        case .invalidSnapshot: "收到的同步资料不完整，已保留本机数据。"
        case .wrongVersion: "两台设备的小念头版本不兼容。"
        case .outdatedConflict: "这条记录已有新变化。可以把这份正文另存为念头。"
        case .unavailable: "暂时连不上 Mac。已保存的修改会在重新连接后同步。"
        case .invalidPairing: "这个配对码无效，请重新扫描 Mac 上的小念头配对码。"
        }
    }
}

struct BoardSyncConflict: Identifiable, Codable, Equatable, Sendable {
    enum Versions: Codable, Equatable, Sendable {
        case idea(current: IdeaRecord?, incoming: IdeaRecord?)
        case project(current: ProjectRecord?, incoming: ProjectRecord?)
    }

    let id: UUID
    let versions: Versions

    init(_ versions: Versions) {
        id = UUID()
        self.versions = versions
    }

    /// 显示顺序与合并时选中的版本一致，空版本标为彻底删除。
    var summaries: (current: String, incoming: String) {
        switch versions {
        case .idea(let current, let incoming):
            return (Self.describe(current), Self.describe(incoming))
        case .project(let current, let incoming):
            return (Self.describe(current), Self.describe(incoming))
        }
    }

    private static func describe(_ record: IdeaRecord?) -> String {
        guard let record else { return "已彻底删除" }
        let content = record.entryKind == .memo ? record.memoTitle + "\n" + record.text : record.text
        return record.deletedAt == nil ? content : "［已删除］\n" + content
    }

    private static func describe(_ record: ProjectRecord?) -> String {
        guard let record else { return "项目已彻底删除" }
        return record.deletedAt == nil ? record.name : "［项目在回收站］" + record.name
    }

    var allowsCopy: Bool {
        if case .idea(_, let incoming) = versions { return incoming != nil }
        return false
    }

    enum Resolution { case keepCurrent, useIncoming, keepBoth }
}

/// 首帧不含任何用户资料。先校验能力，再传请求和快照。
struct SyncHello: Codable {
    static let current = 6
    let version: Int
    let hello: Bool

    init() { version = Self.current; hello = true }

    static func verify(_ data: Data?) throws {
        guard let data, let offer = try? JSONDecoder().decode(Self.self, from: data),
              offer.hello, offer.version == current else { throw BoardSyncError.wrongVersion }
    }
}

struct BoardSyncRequest: Codable, Equatable, Sendable {
    var version: Int
    let id: UUID
    let phoneID: UUID
    let base: BoardSyncSnapshot?
    let phone: BoardSyncSnapshot

    init(phoneID: UUID, base: BoardSyncSnapshot?, phone: BoardSyncSnapshot) {
        version = SyncHello.current
        id = UUID()
        self.phoneID = phoneID
        self.base = base
        self.phone = phone
    }
}

struct BoardSyncReply: Codable, Sendable {
    // v1 留在磁盘的回执没有版本号。网络收包时必须显式验证。
    var version: Int? = SyncHello.current
    let id: UUID
    let board: BoardSyncSnapshot
    let conflicts: [BoardSyncConflict]
    var requiresEmptyLibrary = false
}

/// 元数据放在同一个 SwiftData 库里，确认、合并和待处理内容一次提交。
@Model
final class StoredBoardSync {
    @Attribute(.unique) var id: String
    var payload: Data

    init(id: String, payload: Data) {
        self.id = id
        self.payload = payload
    }
}

struct BoardSyncJournal: Codable {
    var installationID = UUID()
    var pairedPhoneID: UUID?
    var base: BoardSyncSnapshot?
    var pending: BoardSyncRequest?
    var receipt: BoardSyncReply?
    var conflicts: [BoardSyncConflict] = []
    var remoteConflictCount = 0
    var lastSync: Date?
}

enum BoardSyncMerge {
    /// 分别判定正文、归属、排序与删除状态。同一字段两边修改时留待选择。
    static func merge(base: BoardSyncSnapshot, incoming: BoardSyncSnapshot, current: BoardSyncSnapshot) throws
        -> (board: BoardSyncSnapshot, conflicts: [BoardSyncConflict]) {
        try base.validate()
        try incoming.validate()
        try current.validate()
        var conflicts: [BoardSyncConflict] = []
        let projects = mergeRecords(base.projects, incoming.projects, current.projects) { base, incoming, current in
            mergeProject(base, incoming, current, conflicts: &conflicts)
        }
        let projectIDs = Set(projects.map(\.id))
        let ideas = mergeRecords(base.ideas, incoming.ideas, current.ideas) { base, incoming, current in
            mergeIdea(base, incoming, current, conflicts: &conflicts)
        }.compactMap { idea -> IdeaRecord? in
            guard let project = idea.projectID, !projectIDs.contains(project) else { return idea }
            // 项目已被清空时，保留无法归位的来稿，交由用户另存。
            conflicts.append(BoardSyncConflict(.idea(current: nil, incoming: idea)))
            return nil
        }
        return (BoardSyncSnapshot(ideas: ideas, projects: projects), conflicts)
    }

    private static func mergeRecords<Record: Identifiable & Equatable>(
        _ base: [Record], _ incoming: [Record], _ current: [Record],
        resolve: (Record?, Record?, Record?) -> Record?
    ) -> [Record] where Record.ID == UUID {
        let prior = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
        let sent = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
        let latest = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        return Set(prior.keys).union(sent.keys).union(latest.keys).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            let a = prior[id], b = sent[id], c = latest[id]
            if a == b || b == c { return c }
            if a == c { return b }
            return resolve(a, b, c)
        }
    }

    private static func mergeIdea(_ base: IdeaRecord?, _ incoming: IdeaRecord?, _ current: IdeaRecord?,
                                  conflicts: inout [BoardSyncConflict]) -> IdeaRecord? {
        guard let base, let incoming, let current else {
            conflicts.append(BoardSyncConflict(.idea(current: incoming == nil ? nil : current,
                                                    incoming: incoming ?? current)))
            return incoming == nil || current == nil ? nil : current
        }
        if (current.deletedAt != nil) != (incoming.deletedAt != nil) {
            let deleted = current.deletedAt != nil ? current : incoming
            let other = current.deletedAt == nil ? current : incoming
            conflicts.append(BoardSyncConflict(.idea(current: deleted, incoming: other)))
            return deleted
        }
        var conflict = false
        let text = field(base.text, incoming.text, current.text, conflict: &conflict)
        let project = field(base.projectID, incoming.projectID, current.projectID, conflict: &conflict)
        let order = field(base.sortIndex, incoming.sortIndex, current.sortIndex, conflict: &conflict)
        let deletion = [current.deletedAt, incoming.deletedAt].compactMap { $0 }.max()
        var merged = IdeaRecord(id: current.id, text: text, originalText: current.originalText, source: current.source,
                                projectID: project, deletedAt: deletion, createdAt: current.createdAt,
                                updatedAt: max(current.updatedAt, incoming.updatedAt), sortIndex: order)
        let waiting = field(base.waitingIn, incoming.waitingIn, current.waitingIn, conflict: &conflict)
        merged.waitingIn = waiting == project ? waiting : nil
        merged.title = field(base.title, incoming.title, current.title, conflict: &conflict)
        merged.mergedCount = current.mergedCount ?? incoming.mergedCount
        merged.mergeDetails(base: base, incoming: incoming, current: current)
        var alternativeRule: FixedSchedule?
        if let a = base.fixed, let b = incoming.fixed, var c = current.fixed {
            c.mergeMarks(b)
            c.pattern = field(a.pattern, b.pattern, c.pattern, conflict: &conflict)
            c.enabled = field(a.enabled, b.enabled, c.enabled, conflict: &conflict)
            c.minute = field(a.minute, b.minute, c.minute, conflict: &conflict)
            merged.fixed = c
            if b.pattern != a.pattern { c.pattern = b.pattern }
            if b.minute != a.minute { c.minute = b.minute }
            alternativeRule = c
        } else {
            merged.fixed = field(base.fixed, incoming.fixed, current.fixed, conflict: &conflict)
        }
        if conflict {
            // 仅替换有分歧的值，避免处理标题冲突时覆盖另一端单独改过的正文。
            var alternative = IdeaRecord(id: merged.id, text: incoming.text == base.text ? text : incoming.text,
                originalText: merged.originalText, source: merged.source,
                projectID: incoming.projectID == base.projectID ? project : incoming.projectID,
                deletedAt: deletion, createdAt: merged.createdAt, updatedAt: merged.updatedAt,
                sortIndex: incoming.sortIndex == base.sortIndex ? order : incoming.sortIndex)
            alternative.copyDetails(from: merged)
            if let alternativeRule { alternative.fixed = alternativeRule }
            alternative.waitingIn = incoming.waitingIn == alternative.projectID ? incoming.waitingIn : nil
            if incoming.title != base.title { alternative.title = incoming.title }
            conflicts.append(BoardSyncConflict(.idea(current: merged, incoming: alternative)))
        }
        return merged
    }

    private static func mergeProject(_ base: ProjectRecord?, _ incoming: ProjectRecord?, _ current: ProjectRecord?,
                                     conflicts: inout [BoardSyncConflict]) -> ProjectRecord? {
        guard let base, let incoming, let current else {
            conflicts.append(BoardSyncConflict(.project(current: incoming == nil ? nil : current,
                                                       incoming: incoming ?? current)))
            return incoming == nil || current == nil ? nil : current
        }
        var conflict = false
        let name = field(base.name, incoming.name, current.name, conflict: &conflict)
        let color = field(base.colorToken, incoming.colorToken, current.colorToken, conflict: &conflict)
        let deletion = field(base.deletedAt, incoming.deletedAt, current.deletedAt, conflict: &conflict)
        let pin = deletion == nil ? field(base.pinnedAt, incoming.pinnedAt, current.pinnedAt, conflict: &conflict) : nil
        let merged = ProjectRecord(id: current.id, name: name, colorToken: color,
                                   createdAt: current.createdAt, updatedAt: max(current.updatedAt, incoming.updatedAt),
                                   pinnedAt: pin, deletedAt: deletion)
        if conflict { conflicts.append(BoardSyncConflict(.project(current: merged, incoming: incoming))) }
        return merged
    }

    private static func field<T: Equatable>(_ base: T, _ incoming: T, _ current: T, conflict: inout Bool) -> T {
        if incoming == base || incoming == current { return current }
        if current == base { return incoming }
        conflict = true
        return current
    }
}
