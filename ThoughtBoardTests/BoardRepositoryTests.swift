import Foundation
import SwiftData
import XCTest
@testable import ThoughtBoard

final class BoardRepositoryTests: XCTestCase {
    /// 七天整仍不算很久。当地午夜、已删除和已归类记录各有明确边界。
    func testOrganizationFiltersByLocalDayAndStrictAge() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let midnight: TimeInterval = 10 * 86400 - 8 * 3600
        let now = midnight + 3600
        let aged = fixtureIdea(1, created: now - 7 * 86400 - 1)
        let boundary = fixtureIdea(2, created: now - 7 * 86400)
        let today = fixtureIdea(3, created: midnight)
        let yesterday = fixtureIdea(4, created: midnight - 1)
        let list = OrganizationList(ideas: [today, yesterday, boundary, aged,
            fixtureIdea(5, created: midnight, deleted: now), fixtureIdea(6, created: 0, project: UUID())],
            now: Date(timeIntervalSince1970: now), calendar: calendar)
        XCTAssertEqual(list[.all], [today, yesterday, boundary, aged])
        XCTAssertEqual(list[.today], [today])
        XCTAssertEqual(list[.old], [aged])
    }

    /// 批量移动保留屏幕顺序，越过删除槽位。重开后撤销还原原来的空序号、语音和项目时间。
    @MainActor
    func testOrganizationMovePrependsInDisplayOrderAndUndoesAsOneSave() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let project = StoredProject(name: "读书", colorToken: "sage", now: .distantPast)
        let legacy = fixtureIdea(1, created: 1)
        let existing = fixtureIdea(2, created: 2, rank: 2, project: project.id)
        let deleted = fixtureIdea(3, created: 3, rank: -7, deleted: 4, project: project.id)
        context.insert(project)
        for record in [legacy, existing, deleted] { context.insert(StoredIdea(record)) }
        try context.save()
        var saves = 0
        let store = try BoardRepository(container: container) { try $0.save(); saves += 1 }
        let voice = try store.createIdea(text: "语音", source: .speech, projectID: nil)
        let before = store.syncSnapshot
        saves = 0
        let undo = try store.organize([legacy, voice], action: .move(project.id))
        XCTAssertEqual(saves, 1)
        let reopened = try BoardRepository(container: container)
        let moved = reopened.activeIdeas(in: project.id)
        XCTAssertEqual(moved.map(\.id), [voice.id, legacy.id, existing.id])
        XCTAssertEqual(moved.map(\.sortIndex), [-9, -8, 2])
        XCTAssertEqual(moved[0].originalText, voice.originalText)
        XCTAssertEqual(reopened.deletedIdeas(in: project.id), [deleted])
        try store.reload()
        try store.undoOrganization(undo)
        XCTAssertEqual(saves, 2)
        try reopened.reload()
        XCTAssertEqual(reopened.syncSnapshot, before)
        XCTAssertThrowsError(try store.undoOrganization(undo))
    }

    /// 过期、重复的选择，以及一批中任一条被手动恢复，都不允许部分写入。
    @MainActor
    func testOrganizationTrashRejectsStaleRowsAndRestoresEntireBatch() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let a = try store.createIdea(text: "一", source: .typed, projectID: nil)
        let b = try store.createIdea(text: "二", source: .speech, projectID: nil)
        let before = store.syncSnapshot
        XCTAssertThrowsError(try store.organize([a, a], action: .trash))
        let undo = try store.organize([a, b], action: .trash)
        XCTAssertTrue(store.activeIdeas(in: nil).isEmpty)
        XCTAssertEqual(store.ideas.compactMap(\.deletedAt).count, 2)
        try store.undoOrganization(undo)
        XCTAssertEqual(store.syncSnapshot, before)
        let again = try store.organize([a, b], action: .trash)
        try store.restoreIdea(b.id)
        let after = store.syncSnapshot
        XCTAssertThrowsError(try store.undoOrganization(again))
        XCTAssertThrowsError(try store.organize([a, b], action: .trash))
        XCTAssertEqual(store.syncSnapshot, after)
    }

    /// 保存失败和撤销保存失败都保留本地与重开后的完整快照。
    @MainActor
    func testOrganizationSaveAndUndoRollback() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        var fail = false
        let store = try BoardRepository(container: container) { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        let project = try store.createProject(name: "整理", colorToken: "sage")
        let a = try store.createIdea(text: "一", source: .typed, projectID: nil)
        let b = try store.createIdea(text: "二", source: .typed, projectID: nil)
        let before = store.syncSnapshot
        let revision = store.contentRevision
        fail = true
        for action in [BoardRepository.OrganizationAction.move(project.id), .trash] {
            XCTAssertThrowsError(try store.organize([a, b], action: action)) {
                XCTAssertEqual($0 as? BoardRepositoryError, .saveFailed)
            }
            XCTAssertEqual(store.contentRevision, revision)
            XCTAssertEqual(store.syncSnapshot, before)
            XCTAssertEqual(try BoardRepository(container: container).syncSnapshot, before)
        }
        fail = false
        let undo = try store.organize([a, b], action: .move(project.id))
        let moved = store.syncSnapshot
        fail = true
        XCTAssertThrowsError(try store.undoOrganization(undo))
        XCTAssertEqual(store.syncSnapshot, moved)
        XCTAssertEqual(try BoardRepository(container: container).syncSnapshot, moved)
    }

    /// 中文匹配正文，并以创建时间倒序返回项目与首页的结果。
    @MainActor
    func testSearchIdeasMatchesChineseAndLimitsInNewestFirstOrder() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let project = try store.createProject(name: "书桌布置", colorToken: "sand")
        let older = try store.createIdea(text: "量一下书桌尺寸", source: .typed, projectID: project.id)
        let newer = try store.createIdea(text: "书桌旁留一盏灯", source: .typed, projectID: nil)
        try store.updateIdea(older.id, text: "量一下书桌和书架的尺寸", projectID: project.id)
        try store.createIdea(text: "项目名不参与匹配", source: .typed, projectID: project.id)

        XCTAssertEqual(store.searchIdeas(" \n 书桌\t ").map(\.id), [newer.id, older.id])
        XCTAssertEqual(store.searchIdeas("书桌", limit: 1).map(\.id), [newer.id])
        XCTAssertTrue(store.searchIdeas("书桌", limit: 0).isEmpty)
        XCTAssertTrue(store.searchIdeas("书桌", limit: -1).isEmpty)
    }

    /// 匹配忽略大小写和变音符号，空白词和无匹配的词均返回空数组。
    @MainActor
    func testSearchIdeasHandlesCaseDiacriticsBlankAndMissingQuery() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let idea = try store.createIdea(text: "Un Café près du bureau", source: .typed, projectID: nil)

        XCTAssertEqual(store.searchIdeas("CAFE"), [idea])
        XCTAssertEqual(store.searchIdeas("PrÈS"), [idea])
        XCTAssertTrue(store.searchIdeas("").isEmpty)
        XCTAssertTrue(store.searchIdeas(" \n\t ").isEmpty)
        XCTAssertTrue(store.searchIdeas("茶馆").isEmpty)
    }

    /// 检索同时匹配全角词和对应的半角正文。
    @MainActor
    func testSearchIdeasMatchesFullwidthAndHalfwidthCharacters() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let fullwidth = try store.createIdea(text: "记录ＡＢＣ１２３", source: .typed, projectID: nil)
        let halfwidth = try store.createIdea(text: "记录xyz789", source: .typed, projectID: nil)

        XCTAssertEqual(store.searchIdeas("abc123"), [fullwidth])
        XCTAssertEqual(store.searchIdeas("ＸＹＺ７８９"), [halfwidth])
    }

    /// 全部列表跨项目按创建时间倒序，项目恢复时重新纳入。
    @MainActor
    func testAllActiveIdeasIncludesMultipleProjectsAndFollowsTrashAndRestore() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let a = try store.createProject(name: "书房", colorToken: "sand")
        let b = try store.createProject(name: "旅行", colorToken: "sand")
        let first = try store.createIdea(text: "清单", source: .typed, projectID: a.id)
        let second = try store.createIdea(text: "车票", source: .speech, projectID: nil)
        let third = try store.createIdea(text: "路线", source: .typed, projectID: b.id)
        XCTAssertEqual(store.allActiveIdeas.map(\.id), [third.id, second.id, first.id])
        XCTAssertEqual(store.activeIdeas(in: nil).map(\.id), [second.id])
        try store.softDeleteIdea(second.id)
        try store.deleteProject(try XCTUnwrap(store.deletionRequest(for: b.id)))
        XCTAssertEqual(store.allActiveIdeas.map(\.id), [first.id])
        try store.restoreProject(b.id)
        XCTAssertEqual(store.allActiveIdeas.map(\.id), [third.id, first.id])
    }

    /// 删除和恢复项目只改变搜索范围，不恢复已删除的念头。
    @MainActor
    func testProjectSearchFindsOnlyLiveNamesAndDoesNotExpandContents() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let p = try store.createProject(name: "书房Ｃafé", colorToken: "sand")
        _ = try store.createIdea(text: "台灯", source: .typed, projectID: p.id)
        XCTAssertEqual(store.searchProjects(" 书房cafe ").map(\.id), [p.id])
        XCTAssertTrue(store.searchProjects(" ").isEmpty)
        XCTAssertTrue(store.searchIdeas("书房").isEmpty)
        try store.deleteProject(XCTUnwrap(store.deletionRequest(for: p.id)))
        XCTAssertTrue(store.searchProjects("书房").isEmpty)
    }

    @MainActor
    func testSearchIdeasExcludesTrashedIdeasAndProjects() throws {
        let store = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let project = try store.createProject(name: "项目", colorToken: "sand")
        let inside = try store.createIdea(text: "项目里的旅行计划", source: .typed, projectID: project.id)
        let deleted = try store.createIdea(text: "删除的旅行计划", source: .typed, projectID: project.id)
        let active = try store.createIdea(text: "首页的旅行计划", source: .typed, projectID: nil)
        try store.softDeleteIdea(deleted.id)
        let deletion = try XCTUnwrap(store.deletionRequest(for: project.id))
        try store.deleteProject(deletion)

        XCTAssertEqual(store.searchIdeas("旅行").map(\.id), [active.id])
        try store.restoreProject(project.id)
        XCTAssertEqual(store.searchIdeas("旅行").map(\.id), [active.id, inside.id])
    }

    /// 从实际文件读旧记录，显示、刷新与重开都保留每个 ID 的原始序号。
    @MainActor
    func testLegacyDisplayOrderPreservesEveryStoredRankAfterReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Test.store")
        let projectID = UUID()
        let inbox = [
            fixtureIdea(1, created: 30),
            fixtureIdea(2, created: 30),
            fixtureIdea(3, created: 10),
            fixtureIdea(4, created: 40, rank: -2),
            fixtureIdea(5, created: 50, rank: -3),
            fixtureIdea(6, created: 60, rank: -4),
            fixtureIdea(7, created: 70, rank: -5, deleted: 80)
        ]
        let project = [
            fixtureIdea(8, created: 20, project: projectID),
            fixtureIdea(9, created: 70, project: projectID),
            fixtureIdea(10, created: 10, rank: -1, project: projectID),
            fixtureIdea(11, created: 40, rank: 2, project: projectID),
            fixtureIdea(12, created: 30, rank: 4, project: projectID),
            fixtureIdea(13, created: 90, rank: 6, deleted: 100, project: projectID)
        ]
        let all = inbox + project
        let expected = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.sortIndex) })

        func storedRanks(_ container: ModelContainer) throws -> [UUID: Int?] {
            let context = ModelContext(container)
            return Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<StoredIdea>())
                .map { ($0.id, $0.sortIndex) })
        }
        func checkDisplay(_ store: BoardRepository) {
            XCTAssertEqual(store.activeIdeas(in: nil).map(\.id), [inbox[5], inbox[4], inbox[3], inbox[0], inbox[1], inbox[2]].map(\.id))
            XCTAssertEqual(store.activeIdeas(in: projectID).map(\.id), [project[2], project[1], project[0], project[3], project[4]].map(\.id))
        }
        do {
            let container = try BoardRepository.makeContainer(storeURL: url)
            let context = ModelContext(container)
            context.insert(StoredProject(name: "旧项目", colorToken: "sand", now: .distantPast, id: projectID))
            for idea in all { context.insert(StoredIdea(idea)) }
            try context.save()
            XCTAssertEqual(try storedRanks(container), expected)
            let store = try BoardRepository(container: container) { _ in
                XCTFail("读取、显示和重新加载不应提交数据库")
            }
            checkDisplay(store)
            XCTAssertEqual(try storedRanks(container), expected)
            try store.reload()
            checkDisplay(store)
            XCTAssertEqual(try storedRanks(container), expected)
        }
        let reopened = try BoardRepository.makeContainer(storeURL: url)
        XCTAssertEqual(try storedRanks(reopened), expected)
        checkDisplay(try BoardRepository(container: reopened))
        XCTAssertEqual(try storedRanks(reopened), expected)
    }

    /// 从新显示顺序拖回旧顺序应实际保存，撤销恢复空序号和原显示次序。
    @MainActor
    func testDragAndUndoWithMixedLegacySlotsUsesDisplayedOrder() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let project = StoredProject(name: "旧项目", colorToken: "sand", now: .distantPast)
        context.insert(project)
        let fresh = fixtureIdea(1, created: 30, rank: -2, project: project.id)
        let early = fixtureIdea(2, created: 10, project: project.id)
        let late = fixtureIdea(3, created: 20, project: project.id)
        let trashed = fixtureIdea(4, created: 15, rank: 0, deleted: 50, project: project.id)
        let ranked = fixtureIdea(5, created: 12, rank: 4, project: project.id)
        for idea in [fresh, early, late, trashed, ranked] { context.insert(StoredIdea(idea)) }
        try context.save()
        let store = try BoardRepository(container: container)
        let displayed = [fresh, late, early, ranked].map(\.id)
        let dragged = [fresh, early, late, ranked].map(\.id)
        let original = store.ideas
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), displayed)
        XCTAssertNil(try store.reorderIdeas(displayed, in: project.id))
        XCTAssertEqual(store.ideas, original)
        let undo = try XCTUnwrap(store.reorderIdeas(dragged, in: project.id))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), dragged)
        XCTAssertEqual(store.deletedIdeas(in: project.id).first?.sortIndex, 3)
        XCTAssertTrue(try store.undoIdeaOrder(undo))
        try store.reload()
        XCTAssertEqual(store.ideas, original)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), displayed)
    }

    /// 项目复制跟随显示顺序和编号，搜索、回收站和 JSON 导出保留自己的次序。
    @MainActor
    func testLegacyDisplayKeepsSearchTrashExportAndClipboardOrdering() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let project = StoredProject(name: "项目", colorToken: "sand", now: .distantPast)
        let recycledBefore = StoredProject(name: "较早删除", colorToken: "sand", now: .distantPast)
        let recycledAfter = StoredProject(name: "较晚删除", colorToken: "sand", now: .distantPast)
        recycledBefore.deletedAt = Date(timeIntervalSince1970: 60)
        recycledAfter.deletedAt = Date(timeIntervalSince1970: 70)
        for item in [project, recycledBefore, recycledAfter] { context.insert(item) }
        let early = fixtureIdea(1, created: 10, project: project.id)
        let late = fixtureIdea(2, created: 20, project: project.id)
        let pinned = fixtureIdea(3, created: 5, rank: -2, project: project.id)
        let deletedFirst = fixtureIdea(4, created: 40, rank: 0, deleted: 60, project: project.id)
        let deletedLast = fixtureIdea(5, created: 30, rank: 1, deleted: 80, project: project.id)
        for idea in [early, late, pinned, deletedFirst, deletedLast] { context.insert(StoredIdea(idea)) }
        try context.save()
        let store = try BoardRepository(container: container)
        XCTAssertEqual(store.activeIdeas(in: project.id), [pinned, late, early])
        XCTAssertEqual(store.searchIdeas("测试念头"), [late, early, pinned])
        XCTAssertEqual(store.deletedIdeas(in: project.id), [deletedLast, deletedFirst])
        XCTAssertEqual(store.deletedProjects.map(\.id), [recycledAfter.id, recycledBefore.id])
        let data = try store.exportData(driftEnabled: false)
        let exported = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try XCTUnwrap(exported["ideas"] as? [[String: Any]])
        XCTAssertEqual(records.compactMap { $0["id"] as? String },
                       [deletedFirst, deletedLast, late, early, pinned].map { $0.id.uuidString })
        let numbered = "1. \(pinned.text)\n\n2. \(late.text)\n\n3. \(early.text)"
        XCTAssertEqual(store.copyContent(for: project.record, scope: .ideas).text, numbered)
        XCTAssertEqual(store.copyContent(for: project.record, scope: .active).text, "项目\n\n" + numbered)
        XCTAssertEqual(store.copyContent(for: project.record, scope: .all).text,
                       "项目\n\n" + numbered + "\n\n4. ［已删除］\(deletedLast.text)\n\n5. ［已删除］\(deletedFirst.text)")
    }

    private func fixtureIdea(_ number: UInt8, created: TimeInterval, rank: Int? = nil,
                             deleted: TimeInterval? = nil, project: UUID? = nil) -> IdeaRecord {
        let date = Date(timeIntervalSince1970: created)
        return IdeaRecord(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number)),
                          text: "测试念头 \(number)", originalText: nil, source: .typed, projectID: project,
                          deletedAt: deleted.map(Date.init(timeIntervalSince1970:)), createdAt: date,
                          updatedAt: date, sortIndex: rank)
    }

    /// 旧库中有空槽位、手动槽位和删除槽位。逐条核对原记录，并验证重复保存和重开。
    @MainActor
    func testCreationPrependsWithoutChangingExistingRecordsOrRetryPosition() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let project = StoredProject(name: "旧项目", colorToken: "sand", now: .distantPast)
        context.insert(project)
        let slots: [(projectID: UUID?, index: Int?, deletedAt: Date?)] = [
            (nil, nil, nil),
            (project.id, nil, nil),
            (project.id, 4, nil),
            (project.id, -7, Date())
        ]
        let original = slots.enumerated().map { offset, row in
            let createdAt = Date(timeIntervalSince1970: TimeInterval(offset))
            return IdeaRecord(id: UUID(), text: "旧念头 \(offset)", originalText: nil, source: .typed,
                              projectID: row.projectID, deletedAt: row.deletedAt, createdAt: createdAt,
                              updatedAt: createdAt, sortIndex: row.index)
        }
        for idea in original { context.insert(StoredIdea(idea)) }
        try context.save()
        let store = try BoardRepository(container: container)
        let scenarios: [(UUID?, Int, [IdeaRecord])] = [
            (nil, -2, [original[0]]),
            (project.id, -8, [original[1], original[2]])
        ]
        for (scope, firstIndex, oldRows) in scenarios {
            let typed = try store.createIdea(text: "打字或粘贴", source: .typed, projectID: scope)
            let spoken = try store.createIdea(text: "语音草稿", source: .speech, projectID: scope)
            XCTAssertEqual(typed.sortIndex, firstIndex)
            XCTAssertEqual(spoken.sortIndex, firstIndex - 1)
            let expected = [spoken, typed] + oldRows
            XCTAssertEqual(store.activeIdeas(in: scope), expected)
            let revision = store.contentRevision
            XCTAssertEqual(try store.createIdea(text: "重试时内容不同", source: .speech, projectID: scope, id: typed.id), typed)
            XCTAssertEqual(store.contentRevision, revision)
            XCTAssertEqual(store.activeIdeas(in: scope), expected)
            XCTAssertEqual(try BoardRepository(container: container).activeIdeas(in: scope), expected)
        }
        let originalIDs = Set(original.map(\.id))
        XCTAssertEqual(Set(store.ideas.filter { originalIDs.contains($0.id) }.map(\.id)), originalIDs)
        for idea in original {
            XCTAssertEqual(store.ideas.first { $0.id == idea.id }, idea)
        }
    }

    /// 编辑时变更归属置顶，后续仅改正文不改变位置。
    @MainActor
    func testEditedClassificationKeepsExistingSlotsAndSubsequentEditsStayPut() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "读书", colorToken: "mint")
        let existing = try store.createIdea(text: "原文", source: .typed, projectID: project.id)
        let moved = try store.createIdea(text: "归类", source: .typed, projectID: nil)
        try store.saveEditedIdea(moved, text: "改写", projectID: project.id, host: false)
        XCTAssertEqual(store.activeIdeas(in: project.id).first?.id, moved.id)
        XCTAssertEqual(store.activeIdeas(in: project.id).last, existing)
        try store.updateIdea(existing.id, text: "续写", projectID: project.id)
        XCTAssertEqual(store.activeIdeas(in: project.id).last?.sortIndex, existing.sortIndex)
    }

    /// 移入的念头排到项目最前面，项目中负序号和旧 nil 槽位都保留。
    @MainActor
    func testMovePrecedesLegacyAndNewProjectIdeas() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let project = StoredProject(name: "旧项目", colorToken: "sand", now: .distantPast)
        context.insert(project)
        let legacy = IdeaRecord(id: UUID(), text: "未编号", originalText: nil, source: .typed,
                                projectID: project.id, deletedAt: nil, createdAt: .now, updatedAt: .now)
        context.insert(StoredIdea(legacy))
        try context.save()
        let store = try BoardRepository(container: container)
        let incoming = try store.createIdea(text: "移动旧念头", source: .typed, projectID: nil)
        let first = try store.createIdea(text: "新建在前", source: .typed, projectID: project.id)
        try store.classifyUnassignedIdea(incoming.id, into: project.id)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [incoming.id, first.id, legacy.id])
        XCTAssertEqual(Array(store.activeIdeas(in: project.id).suffix(2)), [first, legacy])
        XCTAssertEqual(store.activeIdeas(in: project.id).first?.sortIndex, -3)
    }

    /// 新增在顶部，编辑、恢复和重开保留槽位。旧记录时间并列时用标识稳定排序。
    @MainActor
    func testProjectOrderSurvivesEditsRestoreAndReopen() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let store = try BoardRepository(container: container)
        let project = try store.createProject(name: "顺序", colorToken: "sand")
        let first = try store.createIdea(text: "A", source: .typed, projectID: project.id)
        let second = try store.createIdea(text: "B", source: .typed, projectID: project.id)
        let third = try store.createIdea(text: "C", source: .typed, projectID: project.id)
        let fourth = try store.createIdea(text: "D", source: .typed, projectID: project.id)
        let expected = [fourth.id, third.id, second.id, first.id]
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), expected)
        try store.updateIdea(first.id, text: "A edited", projectID: project.id)
        try store.softDeleteIdea(second.id)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [fourth.id, third.id, first.id])
        try store.restoreIdea(second.id)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), expected)
        XCTAssertEqual(try BoardRepository(container: container).activeIdeas(in: project.id).map(\.id), expected)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.createdAt), [fourth, third, second, first].map(\.createdAt))

        let context = ModelContext(container)
        for record in try context.fetch(FetchDescriptor<StoredIdea>()) {
            record.createdAt = first.createdAt
            record.sortIndex = nil
        }
        try context.save()
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.activeIdeas(in: project.id).map(\.id), expected.sorted { $0.uuidString < $1.uuidString })
    }

    /// 重排只变显示序号，保留删除槽位。拒绝错误集合与保存失败后均可重试。
    @MainActor
    func testProjectReorderPersistenceRestoreAndRollback() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        var fail = false
        let store = try BoardRepository(container: container) { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        let project = try store.createProject(name: "顺序", colorToken: "sage")
        let other = try store.createProject(name: "其他", colorToken: "clay")
        let a = try store.createIdea(text: "A", source: .typed, projectID: project.id)
        let b = try store.createIdea(text: "B", source: .typed, projectID: project.id)
        let c = try store.createIdea(text: "C", source: .typed, projectID: project.id)
        let x = try store.createIdea(text: "X", source: .typed, projectID: other.id)
        try store.softDeleteIdea(b.id)
        XCTAssertThrowsError(try store.reorderIdeas([c.id, x.id], in: project.id))
        fail = true
        XCTAssertThrowsError(try store.reorderIdeas([a.id, c.id], in: project.id))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [c.id, a.id])
        fail = false
        try store.reorderIdeas([a.id, c.id], in: project.id)
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.activeIdeas(in: project.id).map(\.id), [a.id, c.id])
        XCTAssertEqual(reopened.activeIdeas(in: project.id).map(\.createdAt), [a.createdAt, c.createdAt])
        XCTAssertEqual(reopened.activeIdeas(in: project.id).map(\.updatedAt), [a.updatedAt, c.updatedAt])
        let d = try reopened.createIdea(text: "D", source: .typed, projectID: project.id)
        try reopened.restoreIdea(b.id)
        XCTAssertEqual(reopened.activeIdeas(in: project.id).map(\.id), [d.id, a.id, b.id, c.id])
        try reopened.updateIdea(x.id, text: x.text, projectID: project.id)
        XCTAssertEqual(reopened.activeIdeas(in: project.id).first?.id, x.id)
        let legacy = IdeaRecord(id: UUID(), text: "旧版已删除", originalText: nil, source: .typed,
                                projectID: project.id, deletedAt: Date(), createdAt: .distantPast, updatedAt: Date())
        let context = ModelContext(container)
        context.insert(StoredIdea(legacy))
        try context.save()
        let migrated = try BoardRepository(container: container)
        try migrated.restoreIdea(legacy.id)
        XCTAssertEqual(migrated.activeIdeas(in: project.id).last?.id, legacy.id)
        XCTAssertEqual(migrated.activeIdeas(in: project.id).last?.createdAt, legacy.createdAt)
    }

    @MainActor
    func testClassificationUndoRestoresActivityAndProtectsLaterEdits() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        var fail = false
        let store = try BoardRepository(container: container) { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        let project = try store.createProject(name: "书房", colorToken: "sand")
        let other = try store.createProject(name: "后来", colorToken: "sage")
        let note = try store.createIdea(text: "原文", source: .speech, projectID: nil)
        let originalProjects = store.projects
        let undo = try store.classifyUnassignedIdea(note.id, into: project.id)
        XCTAssertEqual(store.projects.first?.id, project.id)
        fail = true
        XCTAssertThrowsError(try store.undoIdeaClassification(undo))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [note.id])
        fail = false
        XCTAssertTrue(try store.undoIdeaClassification(undo))
        XCTAssertEqual(store.projects, originalProjects)
        XCTAssertEqual(try BoardRepository(container: container).activeIdeas(in: nil), [note])

        let olderUndo = try store.classifyUnassignedIdea(note.id, into: project.id)
        try store.updateIdea(note.id, text: "后来改过", projectID: project.id)
        XCTAssertFalse(try store.undoIdeaClassification(olderUndo))
        XCTAssertEqual(store.activeIdeas(in: project.id).first?.text, "后来改过")
        let next = try store.createIdea(text: "另一条", source: .typed, projectID: nil)
        let latestUndo = try store.classifyUnassignedIdea(next.id, into: project.id)
        try store.updateProject(project.id, name: "新书房", colorToken: "sage")
        let editedProject = store.projects.first { $0.id == project.id }
        XCTAssertTrue(try store.undoIdeaClassification(latestUndo))
        XCTAssertEqual(store.projects.first { $0.id == project.id }, editedProject)
        XCTAssertTrue(store.projects.contains { $0.id == other.id })
    }

    @MainActor
    func testOrderUndoRestoresStoredSlotsAndRejectsSupersededOrder() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        var fail = false
        let store = try BoardRepository(container: container) { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        let project = try store.createProject(name: "排序", colorToken: "sand")
        let a = try store.createIdea(text: "A", source: .typed, projectID: project.id)
        let b = try store.createIdea(text: "B", source: .typed, projectID: project.id)
        let c = try store.createIdea(text: "C", source: .typed, projectID: project.id)
        try store.softDeleteIdea(b.id)
        let before = store.ideas
        let undo = try XCTUnwrap(store.reorderIdeas([a.id, c.id], in: project.id))
        fail = true
        XCTAssertThrowsError(try store.undoIdeaOrder(undo))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [a.id, c.id])
        fail = false
        XCTAssertTrue(try store.undoIdeaOrder(undo))
        XCTAssertEqual(try BoardRepository(container: container).ideas, before)
        XCTAssertFalse(try store.undoIdeaOrder(undo))

        let olderUndo = try XCTUnwrap(store.reorderIdeas([a.id, c.id], in: project.id))
        try store.reorderIdeas([c.id, a.id], in: project.id)
        let latestUndo = try XCTUnwrap(store.reorderIdeas([a.id, c.id], in: project.id))
        XCTAssertFalse(try store.undoIdeaOrder(olderUndo))
        XCTAssertTrue(try store.undoIdeaOrder(latestUndo))
        let pending = try XCTUnwrap(store.reorderIdeas([a.id, c.id], in: project.id))
        try store.restoreIdea(b.id)
        XCTAssertFalse(try store.undoIdeaOrder(pending))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [a.id, b.id, c.id])
    }

    /// 移到未分类可重试，编辑保留中文原文、原始语音内容和同名项目身份。
    @MainActor
    func testMoveToUnclassifiedIsIdempotentAndPreservesOriginalSpeech() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "  书房  ", colorToken: "terracotta")
        let other = try store.createProject(name: "书房", colorToken: "sand")
        let draftID = UUID()
        let raw = "  量一下书桌尺寸。\n再量墙面。  "
        let idea = try store.createIdea(text: raw, source: .speech, projectID: project.id, id: draftID)
        XCTAssertEqual(project.name, "书房")
        XCTAssertNotEqual(project.id, other.id)
        XCTAssertEqual(try store.createIdea(text: raw, source: .speech, projectID: other.id, id: draftID), idea)

        let edited = "修正尺寸\n📏"
        try store.updateIdea(idea.id, text: edited, projectID: other.id)
        XCTAssertTrue(store.activeIdeas(in: project.id).isEmpty)
        XCTAssertEqual(store.activeIdeas(in: other.id).first?.originalText, raw)
        try store.moveToUnclassified(idea.id)
        let moved = try XCTUnwrap(store.activeIdeas(in: nil).first)
        try store.moveToUnclassified(idea.id)
        XCTAssertEqual(store.activeIdeas(in: nil), [moved])
        XCTAssertEqual(moved.text, edited)
        XCTAssertEqual(moved.originalText, raw)
        XCTAssertEqual(moved.id, idea.id)
    }

    /// 项目软删除、恢复和彻底删除分别调整真实计数并保留实体身份。
    @MainActor
    func testProjectDeletionAndRestoreRules() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "周末", colorToken: "sand")
        let idea = try store.createIdea(text: "逛展", source: .typed, projectID: project.id)
        let second = try store.createIdea(text: "看书", source: .typed, projectID: project.id)

        XCTAssertThrowsError(try store.permanentlyDeleteIdea(idea.id))
        try store.softDeleteIdea(idea.id)
        let deleted = try XCTUnwrap(store.deletedIdeas(in: project.id).first)
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [second.id])
        XCTAssertNotNil(deleted.deletedAt)

        try store.softDeleteIdea(idea.id)
        XCTAssertEqual(store.deletedIdeas(in: project.id).first, deleted)
        XCTAssertThrowsError(try store.moveToUnclassified(idea.id))

        try store.restoreIdea(idea.id)
        let restored = try XCTUnwrap(store.activeIdeas(in: project.id).first { $0.id == idea.id })
        XCTAssertEqual(restored.createdAt, idea.createdAt)
        XCTAssertEqual(restored.text, idea.text)
        try store.softDeleteIdea(idea.id)
        try store.permanentlyDeleteIdea(idea.id)
        XCTAssertTrue(store.deletedIdeas(in: project.id).isEmpty)
        XCTAssertEqual(store.activeIdeas(in: project.id).count, 1)

        let request = try XCTUnwrap(store.deletionRequest(for: project.id))
        XCTAssertTrue(request.containsIdeas)
        try store.deleteProject(request)
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertEqual(store.deletedProjects.map(\.id), [project.id])
        XCTAssertEqual(store.ideas, [second])
        try store.permanentlyDeleteProject(project.id)
        XCTAssertTrue(store.deletedProjects.isEmpty)
        XCTAssertTrue(store.ideas.isEmpty)
    }

    /// 多选删除整批保存，并且不会修改已经删除或归属于其他项目的记录。
    @MainActor
    func testBatchDeletionIsAtomicAndPreservesIdentity() throws {
        enum ExpectedFailure: Error { case diskUnavailable }
        let container = try BoardRepository.makeContainer(inMemory: true)
        var failSave = false
        let store = try BoardRepository(container: container) { context in
            if failSave { throw ExpectedFailure.diskUnavailable }
            try context.save()
        }
        let project = try store.createProject(name: "书房", colorToken: "sand")
        let other = try store.createProject(name: "周末", colorToken: "sage")
        let first = try store.createIdea(text: "语音原文", source: .speech, projectID: project.id)
        let second = try store.createIdea(text: "补一行字", source: .typed, projectID: project.id)
        let elsewhere = try store.createIdea(text: "另一个项目", source: .typed, projectID: other.id)
        let active = store.activeIdeas(in: project.id)
        XCTAssertThrowsError(try store.softDeleteIdeas([first.id, elsewhere.id], in: project.id))
        failSave = true
        XCTAssertThrowsError(try store.softDeleteIdeas([first.id, second.id], in: project.id))
        XCTAssertEqual(store.activeIdeas(in: project.id), active)
        XCTAssertTrue(store.deletedIdeas(in: project.id).isEmpty)

        failSave = false
        try store.softDeleteIdeas([first.id, second.id], in: project.id)
        let deleted = store.deletedIdeas(in: project.id)
        XCTAssertEqual(Set(deleted.map(\.id)), [first.id, second.id])
        XCTAssertEqual(Set(deleted.compactMap(\.deletedAt)).count, 1)
        XCTAssertEqual(store.activeIdeas(in: other.id), [elsewhere])
        XCTAssertThrowsError(try store.softDeleteIdeas([first.id, second.id], in: project.id))
        XCTAssertEqual(store.deletedIdeas(in: project.id), deleted)
        try store.restoreIdea(first.id)
        XCTAssertThrowsError(try store.softDeleteIdeas([first.id, second.id], in: project.id))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [first.id])
        XCTAssertEqual(store.deletedIdeas(in: project.id).map(\.id), [second.id])
        XCTAssertEqual(store.activeIdeas(in: project.id).first?.originalText, first.originalText)
        XCTAssertEqual(store.activeIdeas(in: project.id).first?.id, first.id)
    }

    /// 三种复制按界面顺序保留全文，仅「复制全部」包含带标记的软删除项。
    @MainActor
    func testCopyProjectTextMatchesVisibleIdeas() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "书房", colorToken: "sand")
        XCTAssertEqual(store.copyText(for: project), "书房")
        XCTAssertEqual(store.copyContent(for: project, scope: .ideas).text, "")
        try store.createIdea(text: "书架\n先量墙面", source: .typed, projectID: project.id)
        let removed = try store.createIdea(text: "已经删除\n保留换行", source: .typed, projectID: project.id)
        try store.createIdea(text: "灯具 👋", source: .typed, projectID: project.id)
        let other = try store.createProject(name: "书房", colorToken: "clay")
        try store.createIdea(text: "同名项目的念头", source: .typed, projectID: other.id)
        try store.softDeleteIdea(removed.id)
        let texts = store.activeIdeas(in: project.id).map(\.text)
        XCTAssertEqual(Set(texts), ["书架\n先量墙面", "灯具 👋"])
        let activeText = "1. \(texts[0])\n\n2. \(texts[1])"
        let all = store.copyContent(for: project, scope: .all)
        XCTAssertEqual(all.text, "书房\n\n\(activeText)\n\n3. ［已删除］已经删除\n保留换行")
        XCTAssertEqual(all.count, 3)
        let active = store.copyContent(for: project, scope: .active)
        XCTAssertEqual(active.text, "书房\n\n\(activeText)")
        XCTAssertEqual(active.count, 2)
        XCTAssertEqual(store.copyText(for: project), active.text)
        let ideasOnly = store.copyContent(for: project, scope: .ideas)
        XCTAssertEqual(ideasOnly.text, activeText)
        XCTAssertEqual(ideasOnly.count, 2)
    }

    /// 真实旧库包含无归属、失败重试和已软删除记录时，迁移只写归属。
    @MainActor
    func testLegacyMigrationPreservesRecordsAndRetriesAtomically() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Legacy.store")
        let time = Date(timeIntervalSince1970: 800)
        let orphan = IdeaRecord(id: UUID(), text: "  保留原文\n📏  ", originalText: "语音原文", source: .speech,
                                projectID: BoardRepository.unclassifiedID, deletedAt: nil, createdAt: time, updatedAt: time)
        let deleted = IdeaRecord(id: UUID(), text: "保留删除状态", originalText: nil, source: .typed,
                                 projectID: BoardRepository.unclassifiedID, deletedAt: time, createdAt: time, updatedAt: time)
        let detached = IdeaRecord(id: UUID(), text: "失效旧归属", originalText: nil, source: .typed,
                                  projectID: UUID(), deletedAt: nil, createdAt: time, updatedAt: time)
        do {
            let legacy = try BoardRepository.makeContainer(storeURL: url)
            let context = ModelContext(legacy)
            context.insert(StoredIdea(orphan))
            context.insert(StoredIdea(deleted))
            context.insert(StoredIdea(detached))
            context.insert(StoredProject(name: "未分类", colorToken: "sage", now: time))
            context.insert(StoredProject(name: "未分类", colorToken: "taupe", now: time, id: BoardRepository.unclassifiedID))
            try context.save()
        }
        let container = try BoardRepository.makeContainer(storeURL: url)
        var reject = true
        let store = try BoardRepository(container: container) { context in
            if reject { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        XCTAssertThrowsError(try store.restoreUnassignedIdeas())
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: store.ideas.map { ($0.id, $0) }),
                       [orphan.id: orphan, deleted.id: deleted, detached.id: detached])
        XCTAssertEqual(store.projects.count, 2)

        reject = false
        try store.restoreUnassignedIdeas()
        let reopened = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        reject = true
        XCTAssertNoThrow(try store.restoreUnassignedIdeas())
        XCTAssertEqual(reopened.projects.count, 1)
        XCTAssertEqual(reopened.projects.first?.colorToken, "sage")
        for source in [orphan, deleted, detached] {
            let migrated = try XCTUnwrap(reopened.ideas.first { $0.id == source.id })
            XCTAssertEqual(migrated, IdeaRecord(
                id: source.id, text: source.text, originalText: source.originalText, source: source.source,
                projectID: nil, deletedAt: source.deletedAt,
                createdAt: source.createdAt, updatedAt: source.updatedAt
            ))
        }
    }

    /// 首页编辑、软删除和归类共享记录。已有项目及用户改过的默认项目不受旧库整理影响。
    @MainActor
    func testUnassignedSaveDeleteRestoreAndClassify() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let context = ModelContext(container)
        context.insert(StoredProject(name: "未分类", colorToken: "slate", now: .now, id: BoardRepository.unclassifiedID))
        try context.save()
        let store = try BoardRepository(container: container)
        let customized = BoardRepository.unclassifiedID
        let existing = try store.createIdea(text: "留在用户选色的项目", source: .typed, projectID: customized)
        let first = try store.createIdea(text: "早一点", source: .typed, projectID: nil)
        let second = try store.createIdea(text: "晚一点", source: .speech, projectID: nil)
        try store.restoreUnassignedIdeas()
        XCTAssertEqual(store.activeIdeas(in: customized), [existing])
        XCTAssertEqual(store.activeIdeas(in: nil).map(\.id), [second.id, first.id])
        try store.updateIdea(second.id, text: "语音校对", projectID: nil)
        try store.softDeleteIdea(first.id)
        XCTAssertEqual(store.activeIdeas(in: nil).map(\.id), [second.id])
        XCTAssertNotNil(store.ideas.first { $0.id == first.id }?.deletedAt)
        try store.restoreIdea(first.id)
        XCTAssertEqual(store.activeIdeas(in: nil).map(\.id), [second.id, first.id])
        try store.updateIdea(second.id, text: "语音校对", projectID: customized)
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.activeIdeas(in: nil), store.activeIdeas(in: nil))
        XCTAssertEqual(reopened.activeIdeas(in: customized).first?.originalText, second.text)
    }

    /// 新增、正文编辑、恢复和重开均按最近活动排序，时间并列使用稳定标识。
    @MainActor
    func testHomeProjectOrderTracksActivityAndStableTies() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let store = try BoardRepository(container: container)
        let a = try store.createProject(name: "A", colorToken: "sand")
        let b = try store.createProject(name: "B", colorToken: "sage")
        XCTAssertEqual(store.projects.map(\.id), [b.id, a.id])
        let first = try store.createIdea(text: "原文", source: .typed, projectID: a.id)
        XCTAssertEqual(store.projects.first?.id, a.id)
        let second = try store.createIdea(text: "另一条", source: .typed, projectID: b.id)
        XCTAssertEqual(store.projects.first?.id, b.id)
        try store.updateIdea(first.id, text: "编辑", projectID: a.id)
        XCTAssertEqual(store.projects.first?.id, a.id)
        try store.softDeleteIdea(second.id)
        try store.updateIdea(first.id, text: "继续编辑", projectID: a.id)
        try store.restoreIdea(second.id)
        XCTAssertEqual(try BoardRepository(container: container).projects.map(\.id), [b.id, a.id])

        let context = ModelContext(container)
        let same = Date(timeIntervalSince1970: 50)
        for item in try context.fetch(FetchDescriptor<StoredIdea>()) { item.updatedAt = same }
        for item in try context.fetch(FetchDescriptor<StoredProject>()) { item.updatedAt = same }
        try context.save()
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.projects.map(\.id), [a.id, b.id].sorted { $0.uuidString < $1.uuidString })
    }

    /// 手动置顶独立于真实活动，保存到磁盘后重开和取消也保持该规则。
    @MainActor
    func testProjectPinsSurviveReopenAndKeepActivityOrderBelowPins() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Board.sqlite")
        let container = try BoardRepository.makeContainer(storeURL: url)
        let store = try BoardRepository(container: container)
        let a = try store.createProject(name: "A", colorToken: "sand")
        let b = try store.createProject(name: "B", colorToken: "sage")
        let c = try store.createProject(name: "C", colorToken: "taupe")
        let d = try store.createProject(name: "D", colorToken: "clay")
        try store.setProjectPinned(b.id, pinned: true)
        try store.setProjectPinned(a.id, pinned: true)
        try store.updateProject(c.id, name: "C 编辑", colorToken: c.colorToken)
        try store.updateProject(d.id, name: d.name, colorToken: d.colorToken)
        XCTAssertEqual(store.projects.map(\.id), [a.id, b.id, c.id, d.id])

        let reopened = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        XCTAssertEqual(reopened.projects, store.projects)
        XCTAssertEqual(reopened.projects.first?.updatedAt, a.updatedAt)
        try reopened.setProjectPinned(a.id, pinned: false)
        XCTAssertEqual(reopened.projects.map(\.id), [b.id, c.id, d.id, a.id])
        let note = try reopened.createIdea(text: "置顶以外的活动", source: .typed, projectID: a.id)
        XCTAssertEqual(reopened.projects.map(\.id), [b.id, a.id, c.id, d.id])
        XCTAssertEqual(reopened.activeIdeas(in: a.id).map(\.id), [note.id])
    }

    /// 软删除、恢复和彻底删除失败时，持久层和显示快照均保持原状。
    @MainActor
    func testFailedSaveRollsBackModelAndPresentation() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        var failNext = false
        let store = try BoardRepository(container: container) { context in
            if failNext {
                failNext = false
                throw CocoaError(.fileWriteUnknown)
            }
            try context.save()
        }
        let project = try store.createProject(name: "测试", colorToken: "sand")
        let other = try store.createProject(name: "保留", colorToken: "sage")
        let idea = try store.createIdea(text: "原文", source: .typed, projectID: project.id)
        let deleted = try store.createIdea(text: "已删除的正文", source: .speech, projectID: project.id)
        let elsewhere = try store.createIdea(text: "其他项目", source: .typed, projectID: other.id)
        try store.softDeleteIdea(deleted.id)

        let savedProjects = store.projects
        let savedIdeas = store.ideas
        failNext = true
        XCTAssertThrowsError(try store.updateIdea(idea.id, text: "后续编辑", projectID: other.id)) { error in
            XCTAssertEqual(error as? BoardRepositoryError, .saveFailed)
        }
        XCTAssertEqual(store.ideas, savedIdeas)

        let request = try XCTUnwrap(store.deletionRequest(for: project.id))
        XCTAssertTrue(request.containsIdeas)
        failNext = true
        XCTAssertThrowsError(try store.deleteProject(request))
        XCTAssertEqual(store.projects, savedProjects)
        XCTAssertEqual(store.ideas, savedIdeas)
        XCTAssertEqual(try BoardRepository(container: container).ideas, savedIdeas)
        try store.deleteProject(request)
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.projects.map(\.id), [other.id])
        XCTAssertEqual(reopened.deletedProjects.map(\.id), [project.id])
        XCTAssertEqual(reopened.ideas, savedIdeas)
        let trashed = store.deletedProjects
        failNext = true
        XCTAssertThrowsError(try store.restoreProject(project.id))
        XCTAssertEqual(store.deletedProjects, trashed)
        failNext = true
        XCTAssertThrowsError(try store.permanentlyDeleteProject(project.id))
        XCTAssertEqual(store.deletedProjects, trashed)
        XCTAssertEqual(store.ideas, savedIdeas)
        try store.permanentlyDeleteProject(project.id)
        XCTAssertEqual(try BoardRepository(container: container).ideas, [elsewhere])
    }

    /// 关联念头增加后，旧确认失效，包括从非空变为仍非空的情况。
    @MainActor
    func testEmptyConfirmationCannotDeleteNewlyAssociatedIdeas() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "空项目", colorToken: "sand")
        let empty = try XCTUnwrap(store.deletionRequest(for: project.id))
        XCTAssertFalse(empty.containsIdeas)
        XCTAssertEqual(empty.message, "确定将「空项目」移入回收站？")
        let idea = try store.createIdea(text: "保留", source: .typed, projectID: project.id)
        try store.softDeleteIdea(idea.id)
        XCTAssertThrowsError(try store.deleteProject(empty)) { error in
            XCTAssertEqual(error as? BoardRepositoryError, .projectChangedBeforeDeletion)
        }
        XCTAssertEqual(store.deletedIdeas(in: project.id).map(\.id), [idea.id])
        let withDeleted = try XCTUnwrap(store.deletionRequest(for: project.id))
        XCTAssertTrue(withDeleted.containsIdeas)
        XCTAssertEqual(withDeleted.message, "删除后，项目和里面的念头会移入回收站，可在回收站恢复。")
        try store.createIdea(text: "新关联", source: .typed, projectID: project.id)
        XCTAssertThrowsError(try store.deleteProject(withDeleted)) { error in
            XCTAssertEqual(error as? BoardRepositoryError, .projectChangedBeforeDeletion)
        }
        try store.deleteProject(try XCTUnwrap(store.deletionRequest(for: project.id)))
        XCTAssertEqual(store.ideas.count, 2)

        let other = try store.createProject(name: "仍为空", colorToken: "sand")
        try store.deleteProject(try XCTUnwrap(store.deletionRequest(for: other.id)))
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertEqual(store.deletedProjects.map(\.id), [other.id, project.id])
    }

    /// 重开、导出、恢复和清空都涵盖原有已删除念头，同时阻止过期编辑和归类。
    @MainActor
    func testProjectTrashSurvivesReopenExportsAndClearsAtomically() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Board.sqlite")
        let container = try BoardRepository.makeContainer(storeURL: url)
        let store = try BoardRepository(container: container)
        let a = try store.createProject(name: "书房", colorToken: "sage")
        let b = try store.createProject(name: "旅行", colorToken: "slate")
        let c = try store.createProject(name: "保留", colorToken: "taupe")
        let active = try store.createIdea(text: "原文", source: .speech, projectID: a.id)
        let hidden = try store.createIdea(text: "已删除", source: .typed, projectID: a.id)
        let tripIdea = try store.createIdea(text: "路线", source: .typed, projectID: b.id)
        let keep = try store.createIdea(text: "保留正文", source: .typed, projectID: c.id)
        let unassigned = try store.createIdea(text: "原未归类", source: .typed, projectID: nil)
        try store.softDeleteIdea(hidden.id)
        try store.setProjectPinned(a.id, pinned: true)
        let original = store.ideas
        try store.deleteProject(try XCTUnwrap(store.deletionRequest(for: a.id)))
        XCTAssertNil(store.deletedProjects.first?.pinnedAt)
        XCTAssertThrowsError(try store.createIdea(text: "过期草稿", source: .typed, projectID: a.id)) {
            XCTAssertEqual($0 as? BoardRepositoryError, .projectInTrash)
        }
        XCTAssertThrowsError(try store.updateIdea(unassigned.id, text: unassigned.text, projectID: a.id))
        XCTAssertThrowsError(try store.moveToUnclassified(active.id))
        XCTAssertThrowsError(try store.permanentlyDeleteProject(c.id))
        XCTAssertEqual(store.ideas, original)

        var fail = false
        let reopened = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url)) { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        try reopened.restoreUnassignedIdeas()
        XCTAssertEqual(reopened.ideas, original)
        XCTAssertEqual(reopened.deletedProjects.map(\.id), [a.id])
        let export = try XCTUnwrap(JSONSerialization.jsonObject(with: reopened.exportData(driftEnabled: false)) as? [String: Any])
        let projects = try XCTUnwrap(export["projects"] as? [[String: Any]])
        XCTAssertEqual(projects.count, 3)
        XCTAssertNotNil(projects.first { $0["id"] as? String == a.id.uuidString }?["deletedAt"])
        XCTAssertEqual((export["ideas"] as? [[String: Any]])?.count, original.count)
        try reopened.restoreProject(a.id)
        XCTAssertNil(reopened.projects.first(where: { $0.id == a.id })?.pinnedAt)
        XCTAssertEqual(reopened.activeIdeas(in: a.id).map(\.id), [active.id])
        XCTAssertEqual(reopened.deletedIdeas(in: a.id).map(\.id), [hidden.id])

        try reopened.deleteProject(try XCTUnwrap(reopened.deletionRequest(for: a.id)))
        try reopened.deleteProject(try XCTUnwrap(reopened.deletionRequest(for: b.id)))
        fail = true
        XCTAssertThrowsError(try reopened.emptyProjectTrash())
        XCTAssertEqual(reopened.deletedProjects.map(\.id), [b.id, a.id])
        XCTAssertEqual(reopened.ideas, original)
        fail = false
        try reopened.emptyProjectTrash()
        let final = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        XCTAssertTrue(final.deletedProjects.isEmpty)
        XCTAssertEqual(final.projects.map(\.id), [c.id])
        XCTAssertEqual(Set(final.ideas.map(\.id)), [keep.id, unassigned.id])
        XCTAssertFalse(final.ideas.contains { $0.id == tripIdea.id })
        XCTAssertThrowsError(try final.restoreProject(a.id))
    }

    @MainActor
    func testProjectColorEditsPreserveOtherProjectTokens() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let store = try BoardRepository(container: container)
        let edited = try store.createProject(name: "色盘", colorToken: "slate")
        let legacy = try store.createProject(name: "旧项目", colorToken: "sand")
        let other = try store.createProject(name: "其他项目", colorToken: "sage")
        for token in ["terracotta", "softTerracotta", "clay", "taupe", "sage", "slate"] {
            try store.updateProject(edited.id, name: edited.name, colorToken: token)
            let reloaded = try BoardRepository(container: container)
            XCTAssertEqual(reloaded.projects.first { $0.id == edited.id }?.colorToken, token)
            XCTAssertEqual(reloaded.projects.first { $0.id == legacy.id }, legacy)
            XCTAssertEqual(reloaded.projects.first { $0.id == other.id }, other)
        }
    }

    /// 用新容器重开真实文件，核对软删除还在且导出完整正文和设置。
    @MainActor
    func testReopenAndVersionedExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Test.store")
        let projectID: UUID
        let deletedID: UUID
        let purgedID: UUID
        do {
            let store = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
            projectID = try store.createProject(name: "导出", colorToken: "clay").id
            deletedID = try store.createIdea(
                text: "完整原文。\n第二行 👋", source: .speech, projectID: projectID
            ).id
            purgedID = try store.createIdea(
                text: "永久删除样例", source: .typed, projectID: projectID
            ).id
            try store.softDeleteIdea(deletedID)
            try store.softDeleteIdea(purgedID)
            try store.permanentlyDeleteIdea(purgedID)
        }

        let reopened = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        XCTAssertEqual(reopened.deletedIdeas(in: projectID).map(\.id), [deletedID])
        XCTAssertTrue(reopened.activeIdeas(in: projectID).isEmpty)
        let data = try reopened.exportData(driftEnabled: false)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 7)
        XCTAssertEqual((json["settings"] as? [String: Bool])?["driftEnabled"], false)
        let ideas = try XCTUnwrap(json["ideas"] as? [[String: Any]])
        XCTAssertEqual(ideas.count, 1)
        XCTAssertEqual(ideas.first?["id"] as? String, deletedID.uuidString)
        XCTAssertEqual(ideas.first?["projectID"] as? String, projectID.uuidString)
        XCTAssertEqual(ideas.first?["source"] as? String, "speech")
        XCTAssertEqual(ideas.first?["originalText"] as? String, "完整原文。\n第二行 👋")
        XCTAssertEqual(ideas.first?["text"] as? String, "完整原文。\n第二行 👋")
        let date = try XCTUnwrap(ideas.first?["deletedAt"] as? String)
        XCTAssertTrue(date.hasSuffix("Z"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(purgedID.uuidString))
    }

    /// 用内存库隔离各个验证场景，保护手机和 Mac 上的个人数据。
    @MainActor
    private func memoryStore() throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
    }
}
