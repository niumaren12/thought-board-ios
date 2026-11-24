import Foundation
import Observation
import SwiftData

enum BoardRepositoryError: LocalizedError, Equatable {
    case blankIdea
    case blankProject
    case missingIdea
    case missingProject
    case invalidIdeaState
    case projectContainsDeletedIdeas(Int)
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .blankIdea: "写一点内容再保存。"
        case .blankProject: "给项目取个名字再保存。"
        case .missingIdea: "这个念头已经找不到了。"
        case .missingProject: "这个项目已经找不到了。"
        case .invalidIdeaState: "这条念头的状态已变化，请重新打开后再试。"
        case let .projectContainsDeletedIdeas(count):
            "这个项目还有\(count)个已删除念头，请先恢复或彻底删除后再删除项目。"
        case .saveFailed: "没能保存，请再试一次。"
        }
    }
}

enum ProjectCopyScope: Equatable {
    case all, active, ideas
}

@MainActor
@Observable
final class BoardRepository {
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let saveContext: (ModelContext) throws -> Void
    private var snapshot: Snapshot

    var ideas: [IdeaRecord] { snapshot.ideas }
    var projects: [ProjectRecord] { snapshot.projects }
    var unassigned: [IdeaRecord] {
        ideas.filter { $0.projectID == nil && $0.deletedAt == nil }
    }

    /// 把库文件放在应用自己的目录。打开失败时保留这些文件供后续恢复。
    static func storeDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("ThoughtBoard", isDirectory: true)
    }

    /// 打开本机库。测试可以传临时路径或使用内存库。
    static func makeContainer(inMemory: Bool = false, storeURL: URL? = nil) throws -> ModelContainer {
        let schema = Schema([StoredIdea.self, StoredProject.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
            )
        } else {
            let directory = try storeURL?.deletingLastPathComponent() ?? storeDirectory()
            var protection: [FileAttributeKey: Any] = [:]
            #if os(iOS)
            protection[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: protection
            )
            configuration = ModelConfiguration(
                schema: schema, url: storeURL ?? directory.appendingPathComponent("Board.store"),
                cloudKitDatabase: .none
            )
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// 专用上下文统一提交，失败时回滚，编辑界面的草稿不由上下文自动保存。
    init(
        container: ModelContainer,
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        self.context = context
        saveContext = save
        snapshot = try Self.readSnapshot(from: context)
    }

    /// 有效念头始终按原始创建时间倒序排列。
    func activeIdeas(in projectID: UUID) -> [IdeaRecord] {
        ideas.filter { $0.projectID == projectID && $0.deletedAt == nil }
    }

    /// 保留复制项目及有效念头的原有纯文本格式。
    func copyText(for project: ProjectRecord) -> String {
        copyContent(for: project, scope: .active).text
    }

    /// 按项目详情的顺序复制全文，已删除标记和计数均从同一批记录派生。
    func copyContent(for project: ProjectRecord, scope: ProjectCopyScope) -> (text: String, count: Int) {
        let active = activeIdeas(in: project.id)
        let records = scope == .all ? active + deletedIdeas(in: project.id) : active
        let numberedIdeas = records.enumerated().map { index, idea in
            let marker = idea.deletedAt == nil ? "" : "［已删除］"
            return "\(index + 1). \(marker)\(idea.text)"
        }
        let sections = scope == .ideas ? numberedIdeas : [project.name] + numberedIdeas
        return (sections.joined(separator: "\n\n"), records.count)
    }

    /// 已删除念头按删除时间倒序，时间相同时以标识稳定排序。
    func deletedIdeas(in projectID: UUID) -> [IdeaRecord] {
        ideas.filter { $0.projectID == projectID && $0.deletedAt != nil }.sorted {
            Self.newestFirst($0.deletedAt ?? $0.createdAt, $0.id, $1.deletedAt ?? $1.createdAt, $1.id)
        }
    }

    /// 使用草稿标识去重，重复的提交只返回现有记录。
    @discardableResult
    func createIdea(
        text: String, source: IdeaSource, projectID: UUID? = nil, id: UUID = UUID()
    ) throws -> IdeaRecord {
        if let existing = ideas.first(where: { $0.id == id }) {
            return existing
        }
        try validate(text: text)
        try validateProject(projectID)
        let now = Date()
        let record = IdeaRecord(
            id: id, text: text, originalText: source == .speech ? text : nil, source: source,
            projectID: projectID, deletedAt: nil, createdAt: now, updatedAt: now
        )
        try commit { context.insert(StoredIdea(record)) }
        return record
    }

    /// 一次保存编辑后的正文和归属，空白输入不会删除念头。
    func updateIdea(_ id: UUID, text: String, projectID: UUID?) throws {
        try validate(text: text)
        try validateProject(projectID)
        let idea = try requireIdea(id)
        guard idea.deletedAt == nil else { throw BoardRepositoryError.invalidIdeaState }
        guard text != idea.text || projectID != idea.projectID else { return }
        try commit {
            idea.text = text
            idea.projectID = projectID
            idea.updatedAt = Date()
        }
    }

    /// 仅把仍在画布上的有效念头移入目标。重复松手不再提交。
    @discardableResult
    func assignIdea(_ id: UUID, to projectID: UUID) throws -> Bool {
        let idea = try requireIdea(id)
        guard idea.deletedAt == nil, idea.projectID == nil else { return false }
        try validateProject(projectID)
        try commit {
            idea.projectID = projectID
            idea.updatedAt = Date()
        }
        return true
    }

    /// 解除当前归属，原记录直接回到首页画布。
    func moveToCanvas(_ id: UUID) throws {
        let idea = try requireIdea(id)
        guard idea.deletedAt == nil else { throw BoardRepositoryError.invalidIdeaState }
        guard idea.projectID != nil else { return }
        try commit {
            idea.projectID = nil
            idea.updatedAt = Date()
        }
    }

    /// 项目内删除只写删除时间，保留全文和项目引用。
    func softDeleteIdea(_ id: UUID) throws {
        let idea = try requireIdea(id)
        guard let projectID = idea.projectID else { throw BoardRepositoryError.invalidIdeaState }
        guard idea.deletedAt == nil else { return }
        try softDeleteIdeas([id], in: projectID)
    }

    /// 先核对所有归属，再一次提交可恢复的删除操作。重复调用不覆盖原删除时间。
    func softDeleteIdeas(_ ids: Set<UUID>, in projectID: UUID) throws {
        guard !ids.isEmpty else { return }
        try validateProject(projectID)
        let items = try ids.map { id in
            let idea = try requireIdea(id)
            guard idea.projectID == projectID else { throw BoardRepositoryError.invalidIdeaState }
            return idea
        }.filter { $0.deletedAt == nil }
        guard !items.isEmpty else { return }
        try commit {
            let now = Date()
            for idea in items {
                idea.deletedAt = now
                idea.updatedAt = now
            }
        }
    }

    /// 恢复仍属于有效项目的念头，列表按原创建时间重新编号。
    func restoreIdea(_ id: UUID) throws {
        let idea = try requireIdea(id)
        guard let projectID = idea.projectID else { throw BoardRepositoryError.invalidIdeaState }
        guard idea.deletedAt != nil else { return }
        try validateProject(projectID)
        try commit {
            idea.deletedAt = nil
            idea.updatedAt = Date()
        }
    }

    /// 仅彻底删除已软删除的念头，入口由界面先完成二次确认。
    func permanentlyDeleteIdea(_ id: UUID) throws {
        guard let idea = try findIdea(id) else { return }
        guard idea.deletedAt != nil, idea.projectID != nil else {
            throw BoardRepositoryError.invalidIdeaState
        }
        try commit { context.delete(idea) }
    }

    /// 未归类删除返回快照供界面短时撤销，库里不保留无入口的软删除项。
    func deleteUnassignedIdea(_ id: UUID) throws -> IdeaRecord {
        let idea = try requireIdea(id)
        guard idea.projectID == nil, idea.deletedAt == nil else {
            throw BoardRepositoryError.invalidIdeaState
        }
        let record = idea.record
        try commit { context.delete(idea) }
        return record
    }

    /// 撤销时重建同一身份的画布记录，重复撤销不会覆盖新数据。
    func undoUnassignedDeletion(_ record: IdeaRecord) throws {
        guard record.projectID == nil, record.deletedAt == nil else {
            throw BoardRepositoryError.invalidIdeaState
        }
        guard try findIdea(record.id) == nil else { return }
        try commit { context.insert(StoredIdea(record)) }
    }

    /// 新建项目允许同名，聚合计数以念头的实际归属为准。
    @discardableResult
    func createProject(name: String, colorToken: String) throws -> ProjectRecord {
        let name = try validatedProjectName(name)
        let project = StoredProject(name: name, colorToken: colorToken, now: Date())
        try commit { context.insert(project) }
        return project.record
    }

    /// 编辑名称和颜色时保留原标识，已经归类的念头继续属于同一项目。
    func updateProject(_ id: UUID, name: String, colorToken: String) throws {
        let name = try validatedProjectName(name)
        let project = try requireProject(id)
        guard name != project.name || colorToken != project.colorToken else { return }
        try commit {
            project.name = name
            project.colorToken = colorToken
            project.updatedAt = Date()
        }
    }

    /// 有软删除项时保留项目。否则在一个提交内先解除归属再删除项目。
    func deleteProjectKeepingIdeas(_ id: UUID) throws {
        let project = try requireProject(id)
        let association: UUID? = id
        let associated = try context.fetch(FetchDescriptor<StoredIdea>(
            predicate: #Predicate { $0.projectID == association }
        ))
        let deletedCount = associated.count { $0.deletedAt != nil }
        guard deletedCount == 0 else {
            throw BoardRepositoryError.projectContainsDeletedIdeas(deletedCount)
        }
        try commit {
            let now = Date()
            for idea in associated {
                idea.projectID = nil
                idea.updatedAt = now
            }
            context.delete(project)
        }
    }

    /// 导出最近一次成功提交的数据，包含可恢复念头和设备设置。
    func exportData(driftEnabled: Bool) throws -> Data {
        try BoardExportSnapshot(
            exportedAt: Date(), projects: projects, ideas: ideas, driftEnabled: driftEnabled
        ).encode()
    }

    private struct Snapshot {
        let ideas: [IdeaRecord]
        let projects: [ProjectRecord]
    }

    /// 生成有固定顺序的值快照，所有调用入口共享同一份保存结果。
    private static func readSnapshot(from context: ModelContext) throws -> Snapshot {
        let ideas = try context.fetch(FetchDescriptor<StoredIdea>()).map(\.record).sorted {
            newestFirst($0.createdAt, $0.id, $1.createdAt, $1.id)
        }
        let projects = try context.fetch(FetchDescriptor<StoredProject>()).map(\.record).sorted {
            newestFirst($0.createdAt, $0.id, $1.createdAt, $1.id)
        }
        return Snapshot(ideas: ideas, projects: projects)
    }

    /// 相同时间按 UUID 排序，重开时次序不会漂移。
    private static func newestFirst(_ time: Date, _ id: UUID, _ otherTime: Date, _ otherID: UUID) -> Bool {
        time == otherTime ? id.uuidString < otherID.uuidString : time > otherTime
    }

    /// 先准备完整快照，再保存并一次发布。失败时界面继续读取旧快照。
    private func commit(_ change: () -> Void) throws {
        change()
        do {
            let nextSnapshot = try Self.readSnapshot(from: context)
            try saveContext(context)
            snapshot = nextSnapshot
        } catch {
            context.rollback()
            throw BoardRepositoryError.saveFailed
        }
    }

    /// 可选查询用于区分重复撤销与真正不存在的记录。
    private func findIdea(_ id: UUID) throws -> StoredIdea? {
        var descriptor = FetchDescriptor<StoredIdea>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// 查出当前保存状态中的念头，避免写入界面过期的数据。
    private func requireIdea(_ id: UUID) throws -> StoredIdea {
        guard let idea = try findIdea(id) else { throw BoardRepositoryError.missingIdea }
        return idea
    }

    /// 按标识获取项目，行为不依赖项目名称是否重复。
    private func requireProject(_ id: UUID) throws -> StoredProject {
        var descriptor = FetchDescriptor<StoredProject>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let project = try context.fetch(descriptor).first else {
            throw BoardRepositoryError.missingProject
        }
        return project
    }

    /// 校验目标项目存在，避免保存后产生无法访问的归属。
    private func validateProject(_ id: UUID?) throws {
        if let id { _ = try requireProject(id) }
    }

    /// 去空白只用于校验，保存原始正文及换行。
    private func validate(text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BoardRepositoryError.blankIdea
        }
    }

    /// 项目名统一去除首尾空白，完整保存用户确认的长名称。
    private func validatedProjectName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BoardRepositoryError.blankProject }
        return trimmed
    }
}
