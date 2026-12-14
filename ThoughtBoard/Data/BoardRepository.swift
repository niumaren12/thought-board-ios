import Foundation
import Observation
import SwiftData

enum BoardRepositoryError: LocalizedError, Equatable {
    case notificationsOff
    case blankIdea
    case blankProject
    case missingIdea
    case missingProject
    case projectInTrash
    case projectNotInTrash
    case invalidIdeaState
    case projectChangedBeforeDeletion
    case saveFailed
    case storeUnavailable
    case reloadFailed

    var errorDescription: String? {
        switch self {
        case .notificationsOff: "没有通知权限，待办仍保留。请在系统设置中允许通知。"
        case .blankIdea: "写一点内容再保存。"
        case .blankProject: "给项目取个名字再保存。"
        case .missingIdea: "这个念头已经找不到了。"
        case .missingProject: "这个项目已经找不到了。"
        case .projectInTrash: "这个项目已移入回收站。"
        case .projectNotInTrash: "这个项目已不在回收站，请重新查看。"
        case .invalidIdeaState: "这条念头的状态已变化，请重新打开后再试。"
        case .projectChangedBeforeDeletion:
            "项目内的念头已变化，请重新确认删除。"
        case .saveFailed: "没能保存，请再试一次。"
        case .storeUnavailable: "没能打开共享资料库，请重试。"
        case .reloadFailed: "没能刷新念头，请重试。"
        }
    }
}

enum ProjectCopyScope: Equatable {
    case all, active, ideas
}

/// 根据项目快照决定确认文案，并在提交时校验确认范围。
struct ProjectDeletion {
    let project: ProjectRecord
    let ideaCount: Int
    var containsIdeas: Bool { ideaCount > 0 }

    var message: String {
        containsIdeas
            ? "删除后，项目和里面的念头会移入回收站，可在回收站恢复。"
            : "确定将「\(project.name)」移入回收站？"
    }
}

@MainActor
@Observable
final class BoardRepository {
    @ObservationIgnored private var context: ModelContext
    @ObservationIgnored private let saveContext: (ModelContext) throws -> Void
    @ObservationIgnored private var latestReorder: [UUID: UUID] = [:]
    @ObservationIgnored private var lists: [UUID?: [IdeaRecord]] = [:]
    @ObservationIgnored private var cachedCounts: [UUID: Int]?
    @ObservationIgnored private var cachedSync: BoardSyncSnapshot?
    private var snapshot: Snapshot
    private(set) var contentRevision: UInt64 = 0

    struct IdeaOrderUndo {
        fileprivate struct Slot: Equatable {
            let id: UUID
            let index: Int?
            let deleted: Bool
            let waitingIn: UUID?

            init(_ idea: IdeaRecord) {
                id = idea.id
                index = idea.sortIndex
                deleted = idea.deletedAt != nil
                waitingIn = idea.waitingIn
            }
        }

        fileprivate let projectID: UUID
        fileprivate let token: UUID
        fileprivate let before: [Slot]
        fileprivate let after: [Slot]
    }

    struct IdeaClassificationUndo {
        fileprivate let before: IdeaRecord
        fileprivate let after: IdeaRecord
        fileprivate let previousProjectActivity: Date
    }

    var ideas: [IdeaRecord] { snapshot.ideas }
    var projects: [ProjectRecord] { snapshot.projects.filter { $0.deletedAt == nil } }
    var deletedProjects: [ProjectRecord] {
        snapshot.projects.filter { $0.deletedAt != nil }.sorted {
            Self.newestFirst($0.deletedAt ?? .distantPast, $0.id, $1.deletedAt ?? .distantPast, $1.id)
        }
    }
    static let unclassifiedID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))

    /// 回收站项目仍持有自己的念头和旧版草稿归属。
    func containsProject(_ id: UUID) -> Bool { snapshot.projects.contains { $0.id == id } }

    /// 将旧版自动创建的默认项目还原为无归属。用户改过名称或颜色的项目继续保留。
    func restoreUnassignedIdeas() throws {
        let projectIDs = Set(snapshot.projects.map(\.id))
        let previousDefault = try findProject(Self.unclassifiedID)
        let automatic = previousDefault.flatMap { project in
            project.deletedAt == nil && project.name == "未分类" && project.colorToken == "taupe" ? project : nil
        }
        let records = try ideas.filter { item in
            guard let id = item.projectID else { return false }
            return id == automatic?.id || !projectIDs.contains(id)
        }.map { try requireIdea($0.id) }
        guard !records.isEmpty || automatic != nil else { return }
        try commit {
            for record in records {
                record.projectID = nil
                record.sortIndex = nil
            }
            if let automatic { context.delete(automatic) }
        }
    }

    /// iPhone 优先使用共享目录，Mac 继续使用原本的本机目录。
    static func storeDirectory() throws -> URL {
        if let shared = sharedStoreDirectory { return shared }
        return try legacyStoreDirectory()
    }

    /// 迁移保留此处的原库，Mac 也继续沿用这个路径。
    static func legacyStoreDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("ThoughtBoard", isDirectory: true)
    }

    static var storeDirectoryAttributes: [FileAttributeKey: Any] {
        #if os(iOS)
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        [:]
        #endif
    }

    /// 只有主应用的默认 iPhone 入口选择并迁移资料库。
    static func makeContainer(inMemory: Bool = false, storeURL: URL? = nil) throws -> ModelContainer {
        #if os(iOS)
        if !inMemory, storeURL == nil {
            return try makeMigratingContainer(legacyDirectory: legacyStoreDirectory(),
                                              sharedDirectory: sharedStoreDirectory, defaults: .standard)
        }
        #endif
        let schema = Schema([StoredIdea.self, StoredProject.self, StoredBoardSync.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
            )
        } else {
            let directory = try storeURL?.deletingLastPathComponent() ?? storeDirectory()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: storeDirectoryAttributes
            )
            configuration = ModelConfiguration(
                schema: schema, url: storeURL ?? directory.appending(path: storeFilename),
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

    /// 回到前台时使用新的上下文，读回其他上下文已提交的记录。
    func reload() throws {
        let refreshed = ModelContext(context.container)
        refreshed.autosaveEnabled = false
        do {
            let latest = try Self.readSnapshot(from: refreshed)
            context = refreshed
            publish(latest)
        } catch {
            throw BoardRepositoryError.reloadFailed
        }
    }

    var activeCounts: [UUID: Int] {
        let entries = snapshot.ideas
        if let cachedCounts { return cachedCounts }
        var counts: [UUID: Int] = [:]
        for entry in entries where entry.deletedAt == nil {
            if let id = entry.projectID { counts[id, default: 0] += 1 }
        }
        cachedCounts = counts
        return counts
    }

    /// 未编号的念头在自己的显示组中按创建时间倒序。
    func activeIdeas(in projectID: UUID?) -> [IdeaRecord] {
        let items = snapshot.ideas
        if let cached = lists[projectID] { return cached }
        let list = items.filter { $0.projectID == projectID && $0.deletedAt == nil }.sorted(by: Self.displayIdeaOrder)
        lists[projectID] = list
        return list
    }

    private static func displayIdeaOrder(_ a: IdeaRecord, _ b: IdeaRecord) -> Bool {
        if a.isWaiting != b.isWaiting { return !a.isWaiting }
        switch (a.sortIndex, b.sortIndex) {
        case (nil, nil):
            return newestFirst(a.createdAt, a.id, b.createdAt, b.id)
        case (nil, let right?):
            return -1 < right
        case (let left?, nil):
            // 显式的 -1 排在空序号组前，两组各自的比较规则保持一致。
            return left <= -1
        case (_?, _?):
            return ideaOrder(a, b)
        }
    }

    /// 首页「全部」和搜索共享有效记录范围，不更改项目内的手动顺序。
    var allActiveIdeas: [IdeaRecord] { Array(visibleIdeas) }

    private var visibleIdeas: LazyFilterSequence<[IdeaRecord]> {
        let trashed = Set(snapshot.projects.lazy.filter { $0.deletedAt != nil }.map(\.id))
        return ideas.lazy.filter { idea in
            idea.deletedAt == nil && !(idea.projectID.map(trashed.contains) ?? false)
        }
    }

    /// 项目与记录使用一致的匹配规则。匹配项目名只返回项目入口，不展开所有下属记录。
    static let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    func searchProjects(_ query: String) -> [ProjectRecord] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        let words = keyword.split(whereSeparator: \.isWhitespace)
        return projects.filter { project in
            words.allSatisfy { project.name.range(of: String($0), options: Self.searchOptions) != nil }
        }
    }

    /// 在按创建时间倒序的快照中搜索正文，排除回收站里的念头和项目。
    func searchIdeas(_ query: String, limit: Int = .max) -> [IdeaRecord] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, limit > 0 else { return [] }
        let words = keyword.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = visibleIdeas.filter { idea in
            let options = Self.searchOptions
            return words.allSatisfy { word in
                idea.text.range(of: word, options: options) != nil
                    || idea.title?.range(of: word, options: options) != nil
            }
        }
        return Array(matches.prefix(limit))
    }

    /// 搜索结果只移动原记录，不把可能已经过期的正文写回。
    func moveSearchResult(_ item: IdeaRecord, to target: UUID?) throws {
        guard !item.isRoutine, try requireIdea(item.id).record == item else {
            throw BoardRepositoryError.invalidIdeaState
        }
        try updateIdea(item.id, text: item.text, projectID: target)
    }

    private static func creationOrder(_ a: IdeaRecord, _ b: IdeaRecord) -> Bool {
        a.createdAt == b.createdAt ? a.id.uuidString < b.id.uuidString : a.createdAt < b.createdAt
    }

    private static func ideaOrder(_ a: IdeaRecord, _ b: IdeaRecord) -> Bool {
        let left = a.sortIndex ?? -1
        let right = b.sortIndex ?? -1
        if left != right { return left < right }
        // 离线时两端可能分配同一个新槽位。保持旧槽位的次序，新槽位并列时按创建时间倒序。
        if left < -1 { return newestFirst(a.createdAt, a.id, b.createdAt, b.id) }
        return creationOrder(a, b)
    }

    /// 旧版有效念头也有位置。没有序号的旧版已删除念头尚没有可恢复的槽位。
    private func projectSlots(_ projectID: UUID) -> [IdeaRecord] {
        ideas.filter { $0.projectID == projectID && ($0.deletedAt == nil || $0.sortIndex != nil) }
            .sorted(by: Self.ideaOrder)
    }

    /// 无原始序号的旧版删除记录恢复时仍追加。
    private func nextSortIndex(in projectID: UUID) -> Int {
        max(-1, ideas.lazy.filter { $0.projectID == projectID }.compactMap(\.sortIndex).max() ?? -1) + 1
    }

    /// 在最前方预留连续槽位，跳过已删除记录，绝不重编号。整批放不下时拒绝写入。
    private func firstSortIndex(in projectID: UUID?, count: Int = 1) throws -> Int {
        let existing = ideas.lazy.filter { $0.projectID == projectID }.compactMap(\.sortIndex).min()
        let (index, overflow) = min(-1, existing ?? -1).subtractingReportingOverflow(count)
        guard !overflow else { throw BoardRepositoryError.saveFailed }
        return index
    }

    /// 跨组只改变当前念头的归组，回到原组时保留它的排序值。
    func setWaiting(_ original: IdeaRecord, waiting: Bool) throws -> IdeaOrderUndo {
        guard let id = original.projectID, original.entryKind == .idea, original.deletedAt == nil,
              original.isWaiting != waiting else { throw BoardRepositoryError.invalidIdeaState }
        _ = try requireProject(id)
        let row = try requireIdea(original.id)
        guard row.record == original else { throw BoardRepositoryError.invalidIdeaState }
        let before = projectSlots(id).map(IdeaOrderUndo.Slot.init)
        try commit { row.waitingIn = waiting ? id : nil }
        let token = UUID()
        latestReorder[id] = token
        return IdeaOrderUndo(projectID: id, token: token, before: before,
                             after: projectSlots(id).map(IdeaOrderUndo.Slot.init))
    }

    /// 只重排有效念头在现有槽位里的次序，已删除念头保留其恢复位置。
    @discardableResult
    func reorderIdeas(_ ids: [UUID], in projectID: UUID) throws -> IdeaOrderUndo? {
        _ = try requireProject(projectID)
        let slots = projectSlots(projectID)
        // 拖拽传入界面顺序，空序号组的显示次序可能与分配槽位的次序不同。
        let active = activeIdeas(in: projectID).map(\.id)
        guard ids.count == active.count, Set(ids) == Set(active) else {
            throw BoardRepositoryError.invalidIdeaState
        }
        guard ids != active else { return nil }
        var ordered = ids.makeIterator()
        let items = try slots.map { slot in try requireIdea(orderedID(for: slot, from: &ordered)) }
        try commit {
            for (index, item) in items.enumerated() { item.sortIndex = index }
        }
        let token = UUID()
        latestReorder[projectID] = token
        return IdeaOrderUndo(projectID: projectID, token: token, before: slots.map(IdeaOrderUndo.Slot.init),
                            after: projectSlots(projectID).map(IdeaOrderUndo.Slot.init))
    }

    /// 只撤销该项目最后一次排序，恢复原有槽位（包括旧记录尚未设置的序号）。
    func undoIdeaOrder(_ undo: IdeaOrderUndo) throws -> Bool {
        guard latestReorder[undo.projectID] == undo.token,
              projects.contains(where: { $0.id == undo.projectID }),
              projectSlots(undo.projectID).map(IdeaOrderUndo.Slot.init) == undo.after else { return false }
        let original = try undo.before.map { (idea: try requireIdea($0.id), index: $0.index, waiting: $0.waitingIn) }
        try commit {
            for slot in original {
                slot.idea.sortIndex = slot.index
                slot.idea.waitingIn = slot.waiting
            }
        }
        latestReorder[undo.projectID] = nil
        return true
    }

    private func orderedID(for slot: IdeaRecord, from order: inout IndexingIterator<[UUID]>) -> UUID {
        slot.deletedAt == nil ? (order.next() ?? slot.id) : slot.id
    }

    /// 保留复制项目及有效念头的原有纯文本格式。
    func copyText(for project: ProjectRecord) -> String {
        copyContent(for: project, scope: .active).text
    }

    /// 复制的次序和编号对应项目详情，已删除念头沿用详情中的续号和标记。
    func copyContent(for project: ProjectRecord, scope: ProjectCopyScope) -> (text: String, count: Int) {
        let active = activeIdeas(in: project.id)
        let records = scope == .all ? active + deletedIdeas(in: project.id) : active.filter { !$0.isWaiting }
        var number = 0
        let numberedIdeas = records.map { idea in
            if idea.isWaiting && idea.deletedAt == nil { return "［等等］\(idea.fullText)" }
            number += 1
            let marker = idea.deletedAt == nil ? "" : "［已删除］"
            return "\(number). \(marker)\(idea.fullText)"
        }
        let sections = scope == .ideas ? numberedIdeas : [project.name] + numberedIdeas
        return (sections.joined(separator: "\n\n"), records.count)
    }

    /// 已删除念头按删除时间倒序，时间相同时以标识稳定排序。
    func deletedIdeas(in projectID: UUID?) -> [IdeaRecord] {
        ideas.filter { $0.projectID == projectID && $0.deletedAt != nil }.sorted {
            Self.newestFirst($0.deletedAt ?? $0.createdAt, $0.id, $1.deletedAt ?? $1.createdAt, $1.id)
        }
    }

    /// 使用草稿标识去重，重复的提交只返回现有记录。
    @discardableResult
    func createIdea(
        text: String, source: IdeaSource, projectID: UUID?, id: UUID = UUID()
    ) throws -> IdeaRecord {
        try reloadIfInsertedExternally()
        if let existing = ideas.first(where: { $0.id == id }) {
            return existing
        }
        try validate(text: text)
        let project = try projectID.map(requireProject)
        let now = Date()
        let record = IdeaRecord(
            id: id, text: text, originalText: source == .speech ? text : nil, source: source,
            projectID: projectID, deletedAt: nil, createdAt: now, updatedAt: now,
            sortIndex: try firstSortIndex(in: projectID)
        )
        try commit(adding: record) {
            context.insert(StoredIdea(record))
            project?.updatedAt = now
        }
        return record
    }

    /// 一次保存编辑后的正文和归属，空白输入不会删除念头。
    func updateIdea(_ id: UUID, text: String, projectID: UUID?) throws {
        try validate(text: text)
        let idea = try requireIdea(id)
        guard idea.deletedAt == nil else { throw BoardRepositoryError.invalidIdeaState }
        guard projectID == nil || !idea.record.isRoutine else { throw BoardRepositoryError.invalidIdeaState }
        guard text != idea.text || projectID != idea.projectID else { return }
        let project = try projectID.map(requireProject)
        let previous = try idea.projectID.flatMap { try findProject($0) }
        guard previous?.deletedAt == nil else { throw BoardRepositoryError.projectInTrash }
        let sortIndex = try idea.projectID == projectID ? idea.sortIndex : projectID.map { try firstSortIndex(in: $0) }
        try commit {
            let now = Date()
            idea.text = text
            if idea.projectID != projectID { idea.waitingIn = nil }
            idea.projectID = projectID
            idea.sortIndex = sortIndex
            idea.updatedAt = now
            previous?.updatedAt = now
            project?.updatedAt = now
        }
    }

    /// 从项目移回首页，沿用正文编辑的归属事务并记录项目活动。
    func moveToUnclassified(_ id: UUID) throws {
        let idea = try requireIdea(id)
        try updateIdea(id, text: idea.text, projectID: nil)
    }

    /// 拖放和项目选择器只接收仍在首页、且仍有效的念头。
    @discardableResult
    func classifyUnassignedIdea(_ id: UUID, into projectID: UUID) throws -> IdeaClassificationUndo {
        let idea = try requireIdea(id)
        guard idea.projectID == nil, idea.deletedAt == nil else { throw BoardRepositoryError.invalidIdeaState }
        let previousActivity = try requireProject(projectID).updatedAt
        let before = idea.record
        try updateIdea(id, text: idea.text, projectID: projectID)
        return IdeaClassificationUndo(before: before, after: idea.record, previousProjectActivity: previousActivity)
    }

    /// 恢复归属和序号，若项目已有后续活动则保留其最近更新时间。
    func undoIdeaClassification(_ undo: IdeaClassificationUndo) throws -> Bool {
        guard let projectID = undo.after.projectID,
              projects.contains(where: { $0.id == projectID }),
              ideas.first(where: { $0.id == undo.after.id }) == undo.after else { return false }
        let idea = try requireIdea(undo.after.id)
        let project = try requireProject(projectID)
        try commit {
            idea.projectID = undo.before.projectID
            idea.sortIndex = undo.before.sortIndex
            idea.updatedAt = undo.before.updatedAt
            if project.updatedAt == undo.after.updatedAt { project.updatedAt = undo.previousProjectActivity }
        }
        return true
    }

    enum OrganizationAction {
        case move(UUID), trash
    }

    /// 只在撤销窗口内保留内存快照，不写入数据库或同步协议。
    struct OrganizationUndo {
        fileprivate let before: [IdeaRecord]
        fileprivate let after: [IdeaRecord]
        fileprivate let project: ProjectRecord?
    }

    /// 按未归类列表的显示顺序置顶。先验证整批和起始编号，再在同一次保存中修改。
    func organize(_ selection: [IdeaRecord], action: OrganizationAction) throws -> OrganizationUndo {
        guard !selection.isEmpty, selection.allSatisfy({ $0.entryKind == .idea && $0.projectID == nil && $0.deletedAt == nil }) else {
            throw BoardRepositoryError.invalidIdeaState
        }
        let before = selection.sorted(by: Self.displayIdeaOrder)
        let items = try matchingIdeas(before)
        let project: StoredProject?
        let first: Int
        switch action {
        case .move(let id):
            project = try requireProject(id)
            first = try firstSortIndex(in: id, count: items.count)
        case .trash:
            project = nil
            first = 0
        }
        let previous = project?.record
        let now = Date()
        try commit {
            for (offset, item) in items.enumerated() {
                if let project {
                    item.projectID = project.id
                    item.sortIndex = first + offset
                } else {
                    item.deletedAt = now
                }
                item.updatedAt = now
            }
            project?.updatedAt = now
        }
        return OrganizationUndo(before: before, after: items.map(\.record), project: previous)
    }

    /// 如果同步或编辑改变了任一条，拒绝整批撤销，避免覆盖后来写入的内容。
    func undoOrganization(_ undo: OrganizationUndo) throws {
        let items = try matchingIdeas(undo.after)
        let project = try undo.project.map { try requireProject($0.id) }
        try commit {
            for (item, original) in zip(items, undo.before) {
                item.projectID = original.projectID
                item.sortIndex = original.sortIndex
                item.deletedAt = original.deletedAt
                item.updatedAt = original.updatedAt
            }
            if let project, let previous = undo.project, project.updatedAt == undo.after.first?.updatedAt {
                project.updatedAt = previous.updatedAt
            }
        }
    }

    /// 使用一次查询，拒绝重复、缺失和已经变化的选择。
    private func matchingIdeas(_ expected: [IdeaRecord]) throws -> [StoredIdea] {
        let ids = Set(expected.map(\.id))
        guard ids.count == expected.count else { throw BoardRepositoryError.invalidIdeaState }
        let records = try context.fetch(FetchDescriptor<StoredIdea>()).filter { ids.contains($0.id) }
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try expected.map { original in
            guard let item = byID[original.id], item.record == original else {
                throw BoardRepositoryError.invalidIdeaState
            }
            return item
        }
    }

    /// 软删除只写删除时间，保留全文和归属。
    func softDeleteIdea(_ id: UUID) throws {
        let idea = try requireIdea(id)
        guard idea.deletedAt == nil else { return }
        try softDeleteIdeas([id], in: idea.projectID)
    }

    /// 只提交全部仍属本项目的有效念头，发现过期标识时保留整批。
    func softDeleteIdeas(_ ids: Set<UUID>, in projectID: UUID?, ordinaryOnly: Bool = false,
                         protectWaiting: Bool = false, confirmed: [UUID: IdeaRecord]? = nil) throws {
        guard !ids.isEmpty else { return }
        let project = try projectID.map(requireProject)
        let items = try ids.map { id in
            let idea = try requireIdea(id)
            guard idea.projectID == projectID, idea.deletedAt == nil,
                  confirmed == nil || confirmed?[id] == idea.record,
                  !protectWaiting || !idea.record.isWaiting,
                  !ordinaryOnly || (idea.record.entryKind == .idea && !idea.record.isWaiting) else {
                throw BoardRepositoryError.invalidIdeaState
            }
            return idea
        }
        let slots: [StoredIdea]
        if let projectID, items.contains(where: { $0.sortIndex == nil }) {
            slots = try projectSlots(projectID).map { try requireIdea($0.id) }
        } else {
            slots = []
        }
        try commit {
            let now = Date()
            for (index, item) in slots.enumerated() { item.sortIndex = index }
            for idea in items {
                idea.deletedAt = now
                idea.updatedAt = now
            }
            project?.updatedAt = now
        }
    }

    /// 项目内有原位置的念头归位，旧版未记录位置的念头追加在末尾。
    func restoreIdea(_ id: UUID) throws {
        let idea = try requireIdea(id)
        guard idea.deletedAt != nil else { return }
        let project = try idea.projectID.map(requireProject)
        let sortIndex = idea.sortIndex ?? idea.projectID.map(nextSortIndex)
        try commit {
            let now = Date()
            idea.deletedAt = nil
            idea.sortIndex = sortIndex
            idea.updatedAt = now
            project?.updatedAt = now
        }
    }

    /// 仅彻底删除已软删除的念头，入口由界面先完成二次确认。
    func permanentlyDeleteIdea(_ id: UUID) throws {
        guard let idea = try findIdea(id) else { return }
        guard idea.deletedAt != nil, let projectID = idea.projectID else {
            throw BoardRepositoryError.invalidIdeaState
        }
        let project = try requireProject(projectID)
        try commit {
            context.delete(idea)
            project.updatedAt = Date()
        }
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

    /// 手动置顶保留独立时间，取消时恢复原有活动顺序。
    func setProjectPinned(_ id: UUID, pinned: Bool) throws {
        let project = try requireProject(id)
        guard (project.pinnedAt != nil) != pinned else { return }
        try commit { project.pinnedAt = pinned ? Date() : nil }
    }

    /// 有效和已删除的念头都计入删除确认。
    func deletionRequest(for id: UUID) -> ProjectDeletion? {
        guard let project = projects.first(where: { $0.id == id }) else { return nil }
        return ProjectDeletion(project: project, ideaCount: ideas.lazy.filter { $0.projectID == id }.count)
    }

    /// 确认后只修改项目，念头的归属、顺序和删除状态保持原样。
    func deleteProject(_ request: ProjectDeletion) throws {
        let id = request.project.id
        let project = try requireProject(id)
        let association: UUID? = id
        let count = try context.fetchCount(FetchDescriptor<StoredIdea>(
            predicate: #Predicate { $0.projectID == association }
        ))
        guard request.ideaCount == count else {
            throw BoardRepositoryError.projectChangedBeforeDeletion
        }
        try commit {
            project.deletedAt = Date()
            project.pinnedAt = nil
        }
    }

    /// 恢复项目只清除删除时间，原来所属的两种念头状态均保留。
    func restoreProject(_ id: UUID) throws {
        let project = try requireDeletedProject(id)
        try commit { project.deletedAt = nil }
    }

    func permanentlyDeleteProject(_ id: UUID) throws {
        try purgeProjects([requireDeletedProject(id)])
    }

    func emptyProjectTrash() throws {
        let projects = try context.fetch(FetchDescriptor<StoredProject>(predicate: #Predicate { $0.deletedAt != nil }))
        try purgeProjects(projects)
    }

    /// 单条和清空共用一次级联事务，失败时不留下部分删除。
    private func purgeProjects(_ items: [StoredProject]) throws {
        guard !items.isEmpty else { return }
        let ids = Set(items.map(\.id))
        let associated = try context.fetch(FetchDescriptor<StoredIdea>()).filter { idea in
            idea.projectID.map(ids.contains) ?? false
        }
        try commit {
            for idea in associated { context.delete(idea) }
            for project in items { context.delete(project) }
        }
    }

    /// 导出最近一次成功提交的数据，包含可恢复念头和设备设置。
    func exportData(driftEnabled: Bool) throws -> Data {
        try BoardExportSnapshot(
            exportedAt: Date(), projects: snapshot.projects, ideas: ideas, driftEnabled: driftEnabled
        ).encode()
    }

    private struct Snapshot: Equatable {
        let ideas: [IdeaRecord]
        let projects: [ProjectRecord]
    }

    /// 生成有固定顺序的值快照，所有调用入口共享同一份保存结果。
    private static func readSnapshot(from context: ModelContext) throws -> Snapshot {
        let ideas = try context.fetch(FetchDescriptor<StoredIdea>()).map { row in
            let item = row.record
            guard row.fixedData == nil || (item.fixed != nil && item.validFixed) else {
                throw BoardRepositoryError.storeUnavailable
            }
            return item
        }.sorted {
            newestFirst($0.createdAt, $0.id, $1.createdAt, $1.id)
        }
        return try Snapshot(ideas: ideas, projects: sortedProjects(context, ideas))
    }

    private static func sortedProjects(_ context: ModelContext, _ ideas: [IdeaRecord]) throws -> [ProjectRecord] {
        // 旧版项目不记录念头活动，排序同时纳入仍保存在项目里的旧念头时间。
        var latestIdeaActivity: [UUID: Date] = [:]
        for idea in ideas {
            guard let projectID = idea.projectID else { continue }
            latestIdeaActivity[projectID] = max(latestIdeaActivity[projectID] ?? .distantPast, idea.updatedAt)
        }
        let projects = try context.fetch(FetchDescriptor<StoredProject>()).map(\.record).sorted {
            if $0.pinnedAt != nil || $1.pinnedAt != nil {
                return newestFirst($0.pinnedAt ?? .distantPast, $0.id, $1.pinnedAt ?? .distantPast, $1.id)
            }
            let time = max($0.updatedAt, latestIdeaActivity[$0.id] ?? .distantPast)
            let otherTime = max($1.updatedAt, latestIdeaActivity[$1.id] ?? .distantPast)
            return newestFirst(time, $0.id, otherTime, $1.id)
        }
        return projects
    }

    /// 相同时间按 UUID 排序，重开时次序不会漂移。
    private static func newestFirst(_ time: Date, _ id: UUID, _ otherTime: Date, _ otherID: UUID) -> Bool {
        time == otherTime ? id.uuidString < otherID.uuidString : time > otherTime
    }

    /// 先准备完整快照，再保存并一次发布。失败时界面继续读取旧快照。
    private func commit(adding newIdea: IdeaRecord? = nil, _ change: () -> Void) throws {
        change()
        do {
            let nextSnapshot: Snapshot
            if let item = newIdea {
                // 单条新增只改变一条念头和所属项目的活动时间。
                var entries = ideas
                let index = entries.firstIndex {
                    Self.newestFirst(item.createdAt, item.id, $0.createdAt, $0.id)
                } ?? entries.endIndex
                entries.insert(item, at: index)
                let groups = try item.projectID == nil ? snapshot.projects : Self.sortedProjects(context, entries)
                nextSnapshot = Snapshot(ideas: entries, projects: groups)
            } else {
                nextSnapshot = try Self.readSnapshot(from: context)
            }
            try saveContext(context)
            publish(nextSnapshot)
        } catch {
            context.rollback()
            throw BoardRepositoryError.saveFailed
        }
    }

    /// 快照有实际内容变化时才增加版本。
    private func publish(_ next: Snapshot) {
        guard next != snapshot else { return }
        lists.removeAll(keepingCapacity: true)
        cachedSync = nil
        cachedCounts = nil
        snapshot = next
        contentRevision &+= 1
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

    /// 查找默认项目或尚未迁移的旧归属时，允许结果为空。
    private func findProject(_ id: UUID) throws -> StoredProject? {
        var descriptor = FetchDescriptor<StoredProject>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// 按标识获取项目，行为不依赖项目名称是否重复。
    private func requireProject(_ id: UUID) throws -> StoredProject {
        guard let project = try findProject(id) else { throw BoardRepositoryError.missingProject }
        guard project.deletedAt == nil else { throw BoardRepositoryError.projectInTrash }
        return project
    }

    private func requireDeletedProject(_ id: UUID) throws -> StoredProject {
        guard let project = try findProject(id) else { throw BoardRepositoryError.missingProject }
        guard project.deletedAt != nil else { throw BoardRepositoryError.projectNotInTrash }
        return project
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

extension BoardRepository {
    /// 首次连接和重连都从这份已经提交的本机数据出发。
    var syncSnapshot: BoardSyncSnapshot {
        let current = snapshot
        if let cachedSync { return cachedSync }
        let value = BoardSyncSnapshot(ideas: current.ideas, projects: current.projects)
        cachedSync = value
        return value
    }

    /// 外部快捷指令只追加。新建和空闲轮询比较数量，实际合并前另行刷新。
    private func reloadIfInsertedExternally() throws {
        if try context.fetchCount(FetchDescriptor<StoredIdea>()) != ideas.count { try reload() }
    }

    /// 编辑窗口打开时远端仍可提交。原记录变动后保存两份正文供选择。
    func saveEditedIdea(_ original: IdeaRecord, text: String, projectID: UUID?, host: Bool) throws {
        try validate(text: text)
        guard text != original.text || projectID != original.projectID else { return }
        let current = ideas.first { $0.id == original.id }
        if let current, current.text == original.text, current.projectID == original.projectID,
           current.deletedAt == original.deletedAt,
           current.projectID.map({ id in projects.contains { $0.id == id } }) ?? true {
            try updateIdea(original.id, text: text, projectID: projectID)
            return
        }
        var incoming = IdeaRecord(id: original.id, text: text, originalText: original.originalText,
                                  source: original.source, projectID: projectID, deletedAt: nil,
                                  createdAt: original.createdAt, updatedAt: Date(), sortIndex: original.sortIndex)
        incoming.copyDetails(from: original)
        var journal = try syncJournal(host: host)
        journal.conflicts.append(BoardSyncConflict(.idea(current: current, incoming: incoming)))
        try saveSync(journal, host: host)
    }

    /// 分别读取手机待发送的资料和 Mac 已确认的资料。
    func syncJournal(host: Bool) throws -> BoardSyncJournal {
        guard let row = try syncRow(host: host) else { return BoardSyncJournal() }
        return try JSONDecoder().decode(BoardSyncJournal.self, from: row.payload)
    }

    /// 在发包前冻结本次内容。程序重开或没有收到回复时，重发同一个标识。
    func preparePhoneSync() throws -> BoardSyncRequest {
        try reloadIfInsertedExternally()
        var journal = try syncJournal(host: false)
        if var pending = journal.pending {
            guard (1...SyncHello.current).contains(pending.version) else { throw BoardSyncError.wrongVersion }
            pending.version = SyncHello.current
            return pending
        }
        let request = BoardSyncRequest(phoneID: journal.installationID, base: journal.base, phone: syncSnapshot)
        if journal.base != request.phone {
            journal.pending = request
            try saveSync(journal, host: false)
        }
        return request
    }

    /// Mac 在一个事务里保存合并结果和回执。只有首次连接才使用空库规则。
    func acceptPhoneSync(_ request: BoardSyncRequest) throws -> BoardSyncReply {
        guard request.version == SyncHello.current else { throw BoardSyncError.wrongVersion }
        try request.phone.validate()
        var journal = try syncJournal(host: true)
        if let phoneID = journal.pairedPhoneID, phoneID != request.phoneID { throw BoardSyncError.invalidPairing }
        if var receipt = journal.receipt, receipt.id == request.id {
            guard (1...SyncHello.current).contains(receipt.version ?? 1) else { throw BoardSyncError.wrongVersion }
            receipt.version = SyncHello.current
            return receipt
        }
        let current = syncSnapshot
        let result: BoardSyncSnapshot
        if let base = request.base {
            if base == request.phone {
                return BoardSyncReply(id: request.id, board: current, conflicts: journal.conflicts)
            }
            let merged = try BoardSyncMerge.merge(base: base, incoming: request.phone, current: current)
            result = merged.board
            journal.conflicts.append(contentsOf: merged.conflicts)
        } else {
            if !current.isEmpty && !request.phone.isEmpty {
                return BoardSyncReply(id: request.id, board: current, conflicts: journal.conflicts,
                                      requiresEmptyLibrary: true)
            }
            result = current.isEmpty ? request.phone : current
        }
        let reply = BoardSyncReply(id: request.id, board: result, conflicts: journal.conflicts)
        journal.pairedPhoneID = request.phoneID
        journal.receipt = reply
        journal.lastSync = Date()
        try saveSync(journal, host: true, board: result)
        return reply
    }

    /// 回复到达时保留发送期间新增的本机修改，并把上次同步游标与资料一起提交。
    func applyPhoneSync(_ reply: BoardSyncReply, for request: BoardSyncRequest) throws {
        guard request.version == SyncHello.current, reply.version == SyncHello.current else {
            throw BoardSyncError.wrongVersion
        }
        guard reply.id == request.id, !reply.requiresEmptyLibrary else { throw BoardSyncError.invalidSnapshot }
        var journal = try syncJournal(host: false)
        guard journal.pending == nil || journal.pending?.id == request.id else { throw BoardSyncError.invalidSnapshot }
        // 完全相同的回包不改库，连接时间由会话维护。新记录留给下一轮。
        if journal.pending == nil, journal.base == reply.board, request.phone == reply.board,
           journal.remoteConflictCount == reply.conflicts.count {
            try reloadIfInsertedExternally()
            return
        }
        try reload()
        let merged = try BoardSyncMerge.merge(base: request.phone, incoming: syncSnapshot, current: reply.board)
        journal.pending = nil
        journal.base = reply.board
        journal.remoteConflictCount = reply.conflicts.count
        journal.conflicts.append(contentsOf: merged.conflicts)
        journal.lastSync = Date()
        try saveSync(journal, host: false, board: merged.board)
    }

    /// 解除配对时清除发送游标和回执，保留本机资料与未处理的冲突。
    func forgetSyncPeer(host: Bool) throws {
        var journal = try syncJournal(host: host)
        journal.base = nil
        journal.pending = nil
        journal.receipt = nil
        journal.remoteConflictCount = 0
        journal.pairedPhoneID = nil
        journal.lastSync = nil
        try saveSync(journal, host: host)
    }

    /// 按确认后的版本保存或另存。发现期间有新编辑时保留冲突供重新选择。
    func resolveSyncConflict(_ id: UUID, host: Bool, choice: BoardSyncConflict.Resolution) throws {
        var journal = try syncJournal(host: host)
        guard let conflict = journal.conflicts.first(where: { $0.id == id }) else { return }
        var ideas = snapshot.ideas
        var projects = snapshot.projects
        if choice != .keepCurrent {
            switch conflict.versions {
            case .idea(let current, let incoming):
                guard let incoming else { throw BoardSyncError.outdatedConflict }
                let exists = ideas.first { $0.id == incoming.id }
                if choice == .useIncoming && exists != current { throw BoardSyncError.outdatedConflict }
                let project = incoming.projectID.flatMap { target in self.projects.contains { $0.id == target } ? target : nil }
                let newID = choice == .keepBoth ? UUID() : incoming.id
                let sortIndex: Int? = if choice == .keepBoth {
                    try firstSortIndex(in: project)
                } else if project == incoming.projectID {
                    incoming.sortIndex
                } else {
                    project.map(nextSortIndex)
                }
                if choice == .useIncoming { ideas.removeAll { $0.id == incoming.id } }
                var copy = IdeaRecord(id: newID, text: incoming.text, originalText: incoming.originalText,
                                        source: incoming.source, projectID: project, deletedAt: nil,
                                        createdAt: choice == .keepBoth ? Date() : incoming.createdAt, updatedAt: Date(),
                                        sortIndex: sortIndex)
                copy.copyDetails(from: incoming)
                ideas.append(copy)
            case .project(let current, let incoming):
                guard choice == .useIncoming, let incoming,
                      projects.first(where: { $0.id == incoming.id }) == current else {
                    throw BoardSyncError.outdatedConflict
                }
                projects.removeAll { $0.id == incoming.id }
                projects.append(incoming)
            }
        }
        journal.conflicts.removeAll { $0.id == id }
        try saveSync(journal, host: host, board: BoardSyncSnapshot(ideas: ideas, projects: projects))
    }

    private func syncRow(host: Bool) throws -> StoredBoardSync? {
        let key = host ? "host" : "phone"
        var descriptor = FetchDescriptor<StoredBoardSync>(predicate: #Predicate { $0.id == key })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// 应用快照只更新变化的记录，不用传入的库文件替换正在使用的数据库。
    private func saveSync(_ journal: BoardSyncJournal, host: Bool, board: BoardSyncSnapshot? = nil) throws {
        let payload = try JSONEncoder().encode(journal)
        let row = try syncRow(host: host)
        var oldIdeas: [UUID: StoredIdea] = [:]
        var oldProjects: [UUID: StoredProject] = [:]
        if let board {
            try board.validate()
            oldIdeas = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<StoredIdea>()).map { ($0.id, $0) })
            oldProjects = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<StoredProject>()).map { ($0.id, $0) })
        }
        try commit {
            if let board {
                for project in board.projects {
                    let existing = oldProjects.removeValue(forKey: project.id)
                    if existing?.record == project { continue }
                    let row = existing ?? StoredProject(name: project.name, colorToken: project.colorToken,
                                                        now: project.createdAt, id: project.id)
                    row.name = project.name
                    row.colorToken = project.colorToken
                    row.createdAt = project.createdAt
                    row.updatedAt = project.updatedAt
                    row.pinnedAt = project.pinnedAt
                    row.deletedAt = project.deletedAt
                    if existing == nil { context.insert(row) }
                }
                for idea in board.ideas {
                    if let row = oldIdeas.removeValue(forKey: idea.id) {
                        if row.record == idea { continue }
                        row.text = idea.text
                        row.originalText = idea.originalText
                        row.sourceRaw = idea.source.rawValue
                        row.projectID = idea.projectID
                        row.deletedAt = idea.deletedAt
                        row.createdAt = idea.createdAt
                        row.updatedAt = idea.updatedAt
                        row.sortIndex = idea.sortIndex
                        row.applyDetails(idea)
                    } else {
                        context.insert(StoredIdea(idea))
                    }
                }
                // 外部写入可能发生在刷新之后。只删除确实参与过本轮比较的记录。
                let compared = Set(ideas.map(\.id))
                for orphan in oldIdeas.values where compared.contains(orphan.id) { context.delete(orphan) }
                for removed in oldProjects.values { context.delete(removed) }
            }
            if let row { row.payload = payload }
            else { context.insert(StoredBoardSync(id: host ? "host" : "phone", payload: payload)) }
        }
    }
}

extension BoardRepository {
    var todos: [IdeaRecord] { visibleIdeas.filter { $0.entryKind == .todo } }

    /// 空选择仅在用户明确新建且填写正文时允许。批量转换只提交一次。
    @discardableResult
    func schedule(_ originals: [IdeaRecord], plan: TodoPlan, newText: String? = nil,
                  projectID: UUID? = nil, now: Date = Date()) throws -> TodoUndo {
        guard originals.allSatisfy({ !$0.isRoutine && $0.deletedAt == nil && $0.entryKind != .memo }),
              originals.isEmpty == (newText != nil) else { throw BoardRepositoryError.invalidIdeaState }
        let recurrence = try plan.repeatDays.map { interval -> Data in
            guard (1...365).contains(interval) else { throw BoardRepositoryError.invalidIdeaState }
            let pattern = FixedPattern(frequency: .interval, interval: interval)
            return try JSONEncoder().encode(FixedSchedule(pattern: pattern, untilDone: true))
        }
        var rows = try matchingIdeas(originals)
        if let newText {
            try validate(text: newText)
            if let projectID { _ = try requireProject(projectID) }
            rows = [StoredIdea(IdeaRecord(id: UUID(), text: newText, originalText: nil, source: .typed,
                projectID: projectID, deletedAt: nil, createdAt: now, updatedAt: now,
                sortIndex: try firstSortIndex(in: projectID)))]
        }
        for row in rows {
            if let id = row.projectID { _ = try requireProject(id) }
        }
        let date = TodoPlan.key(plan.day)
        try commit {
            for row in rows {
                if originals.isEmpty { context.insert(row) }
                if row.kindRaw != EntryKind.todo.rawValue {
                    row.waitingIn = nil
                    row.kindRaw = EntryKind.todo.rawValue
                    row.kindChangedAt = now
                }
                row.fixedData = recurrence
                if date != row.plannedDate { row.plannedDate = date; row.dayChangedAt = now }
                if plan.slot.rawValue != row.timeSlotRaw {
                    row.timeSlotRaw = plan.slot.rawValue
                    row.slotChangedAt = now
                }
                if plan.reminder != row.reminderAt {
                    row.reminderAt = plan.reminder
                    row.reminderChangedAt = now
                }
                row.updatedAt = now
            }
        }
        return TodoUndo(before: originals, after: rows.map(\.record), inserted: originals.isEmpty)
    }

    /// 撤销只针对本次修改，不能覆盖同步后收到的编辑。
    func undoSchedule(_ change: TodoUndo) throws {
        let rows = try matchingIdeas(change.after)
        try commit {
            if change.inserted { rows.forEach { context.delete($0) } }
            for (row, old) in zip(rows, change.before) {
                row.applyDetails(old)
                row.updatedAt = old.updatedAt
            }
        }
    }

    /// 完成和取消完成同时更新状态、完成时间及其独立的同步时间。
    func toggleDone(_ original: IdeaRecord, now: Date = Date()) throws {
        if original.isRoutine { return try toggleFixed(original, on: now, now: now) }
        guard original.entryKind == .todo, original.deletedAt == nil,
              let row = try matchingIdeas([original]).first else { throw BoardRepositoryError.invalidIdeaState }
        if let id = row.projectID { _ = try requireProject(id) }
        try commit {
            row.isDone = !original.completed
            row.doneAt = original.completed ? nil : now
            row.doneChangedAt = now
            row.updatedAt = now
        }
    }
}

extension BoardRepository {
    var memos: [IdeaRecord] { visibleIdeas.filter { $0.entryKind == .memo } }

    /// 首次保存与编辑使用相同校验，拒绝用过期编辑器覆盖另一台设备的新内容。
    @discardableResult
    func saveMemo(_ original: IdeaRecord?, title: String, text: String, projectID: UUID?) throws -> IdeaRecord {
        try validate(text: text)
        let project = try projectID.map(requireProject)
        let now = Date()
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedTitle = clean.isEmpty ? nil : clean
        let row: StoredIdea
        let rank: Int?
        if let original {
            guard original.entryKind == .memo, original.deletedAt == nil,
                  let current = try matchingIdeas([original]).first else { throw BoardRepositoryError.invalidIdeaState }
            if let id = original.projectID { _ = try requireProject(id) }
            if original.title == savedTitle && text == original.text && original.projectID == projectID { return original }
            row = current
            rank = try projectID == original.projectID ? current.sortIndex : firstSortIndex(in: projectID)
        } else {
            rank = try firstSortIndex(in: projectID)
            row = StoredIdea(IdeaRecord(id: UUID(), text: text, originalText: nil, source: .typed,
                projectID: projectID, deletedAt: nil, createdAt: now, updatedAt: now, sortIndex: rank))
        }
        try commit {
            if original == nil {
                row.kindRaw = EntryKind.memo.rawValue
                row.kindChangedAt = now
                context.insert(row)
            }
            row.title = savedTitle
            row.text = text
            row.updatedAt = now
            row.projectID = projectID
            row.sortIndex = rank
            project?.updatedAt = now
        }
        return row.record
    }

    /// 同一事务软删除原条并插入合并结果。撤销之前保存原排序和时间。
    func mergeMemo(_ preview: MemoPreview, title: String) throws -> MemoMergeUndo {
        let rows = try matchingIdeas(preview.sources)
        for id in Set(preview.sources.compactMap(\.projectID)) { _ = try requireProject(id) }
        try validate(text: preview.text)
        let now = Date()
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var memo = IdeaRecord(id: UUID(), text: preview.text, originalText: nil, source: .typed,
            projectID: preview.projectID, deletedAt: nil, createdAt: now, updatedAt: now,
            sortIndex: try firstSortIndex(in: preview.projectID))
        memo.kind = .memo
        memo.kindChangedAt = now
        memo.title = clean.isEmpty ? nil : clean
        memo.mergedCount = rows.count
        try commit {
            context.insert(StoredIdea(memo))
            for row in rows {
                row.deletedAt = now
                row.updatedAt = now
            }
        }
        return MemoMergeUndo(memo: memo, before: preview.sources, after: rows.map(\.record))
    }

    /// 不删除用户已继续编辑过的备忘录，也不覆盖已单独恢复的念头。
    func undoMergeMemo(_ undo: MemoMergeUndo) throws {
        let rows = try matchingIdeas(undo.after)
        guard let memo = try matchingIdeas([undo.memo]).first else { throw BoardRepositoryError.invalidIdeaState }
        for id in Set(undo.before.compactMap(\.projectID)) { _ = try requireProject(id) }
        try commit {
            context.delete(memo)
            for (row, source) in zip(rows, undo.before) {
                row.deletedAt = source.deletedAt
                row.updatedAt = source.updatedAt
            }
        }
    }
}

extension BoardRepository {
    /// 只更新用户设置，完成历史只能通过逐日勾选修改。
    func saveFixed(_ original: IdeaRecord?, text: String, start: Date, slot: DaySlot,
                   settings: FixedSchedule, now: Date = .now) throws {
        try validate(text: text)
        var rule = settings
        rule.marks = original?.fixed?.marks ?? [:]
        guard rule.valid, rule.untilDone != true else { throw BoardRepositoryError.invalidIdeaState }
        let data = try JSONEncoder().encode(rule)
        let row: StoredIdea
        if let original {
            guard original.isRoutine, original.deletedAt == nil,
                  let existing = try matchingIdeas([original]).first else { throw BoardRepositoryError.invalidIdeaState }
            row = existing
        } else {
            row = StoredIdea(IdeaRecord(id: UUID(), text: text, originalText: nil, source: .typed,
                projectID: nil, deletedAt: nil, createdAt: now, updatedAt: now, sortIndex: try firstSortIndex(in: nil)))
        }
        let key = TodoPlan.key(start)
        try commit {
            if original == nil {
                context.insert(row)
                row.kindRaw = EntryKind.todo.rawValue
                row.kindChangedAt = now
            }
            row.text = text
            if key != row.plannedDate { row.plannedDate = key; row.dayChangedAt = now }
            if row.timeSlotRaw != slot.rawValue { row.timeSlotRaw = slot.rawValue; row.slotChangedAt = now }
            row.fixedData = data
            row.updatedAt = now
        }
    }

    func setFixedEnabled(_ original: IdeaRecord, _ enabled: Bool) throws {
        guard original.isRoutine, var rule = original.fixed, let start = TodoPlan.date(original.plannedDate) else {
            throw BoardRepositoryError.invalidIdeaState
        }
        rule.enabled = enabled
        try saveFixed(original, text: original.text, start: start, slot: original.timeSlot ?? .anytime, settings: rule)
    }

    func deleteFixed(_ original: IdeaRecord) throws {
        guard original.isRoutine, original.deletedAt == nil else { throw BoardRepositoryError.invalidIdeaState }
        _ = try matchingIdeas([original])
        try softDeleteIdea(original.id)
    }

    func toggleFixed(_ original: IdeaRecord, on day: Date, now: Date = .now) throws {
        guard original.isRoutine, var rule = original.fixed, original.scheduled(on: day),
              let row = try matchingIdeas([original]).first else { throw BoardRepositoryError.invalidIdeaState }
        let key = TodoPlan.key(day)
        rule.marks[key] = FixedMark(done: !original.marked(on: day), text: original.text,
                                     slot: original.timeSlot ?? .anytime, changed: now)
        let data = try JSONEncoder().encode(rule)
        try commit { row.fixedData = data; row.updatedAt = now }
    }
}
