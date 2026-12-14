import XCTest
import SwiftData
@testable import ThoughtBoard

@MainActor
final class TodoTests: XCTestCase {
    private func board() throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
    }
    private let date = Date(timeIntervalSince1970: 1800000000)
    private var plan: TodoPlan { TodoPlan(day: date, slot: .morning, reminder: date) }

    /// 把实际旧版生成的 SQLite 副本升级两次，和升级前的冻结快照逐字段比较。
    func testUpgradeFromLegacyDatabaseAndRetry() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/fixtures/Sample.store")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = dir.appendingPathComponent("Board.store")
        try FileManager.default.copyItem(at: fixture, to: store)
        let old = try JSONDecoder().decode(BoardSyncRequest.self, from: Data(contentsOf: fixture.appendingPathExtension("expected")))
        XCTAssertEqual(old.version, 1)
        let backup = try BoardExportSnapshot.read(Data(contentsOf: fixture.appendingPathExtension("export")))
        XCTAssertEqual(backup.schemaVersion, 2)
        XCTAssertEqual(BoardSyncSnapshot(ideas: backup.ideas, projects: backup.projects), old.phone)
        XCTAssertEqual(Set(old.phone.ideas.map(\.sortIndex)), [nil, -7, -1, 0, 2, 17])
        XCTAssertEqual(old.phone.ideas.count, 7)
        XCTAssertEqual(old.phone.projects.count, 2)
        let mac = try board()
        for pass in 0...1 {
            let phone = try BoardRepository(container: BoardRepository.makeContainer(storeURL: store))
            XCTAssertEqual(phone.syncSnapshot, old.phone)
            XCTAssertTrue(phone.ideas.allSatisfy { $0.entryKind == .idea && !$0.completed && $0.reminderAt == nil })
            let request = try phone.preparePhoneSync()
            XCTAssertEqual(request.version, SyncHello.current)
            XCTAssertEqual(request.id, old.id)
            XCTAssertEqual(request.phone, old.phone)
            let receipt = try mac.acceptPhoneSync(request)
            if pass == 1 {
                try phone.applyPhoneSync(receipt, for: request)
                XCTAssertNil(try phone.syncJournal(host: false).pending)
            }
        }
        XCTAssertEqual(mac.syncSnapshot, old.phone)
    }

    /// v1 客户端不会握手。旧 Mac 关闭连接时不能发正文或消费重试标识。
    func testRefusesLegacyPeersBeforeApplyingData() throws {
        let phone = try board()
        let mac = try board()
        try phone.schedule([], plan: plan, newText: "私有待办")
        let request = try phone.preparePhoneSync()
        var old = request
        old.version = 1
        XCTAssertThrowsError(try SyncHello.verify(JSONEncoder().encode(old)))
        XCTAssertThrowsError(try mac.acceptPhoneSync(old))
        XCTAssertTrue(mac.syncSnapshot.isEmpty)
        XCTAssertNil(try mac.syncJournal(host: true).receipt)
        let greeting = try JSONEncoder().encode(SyncHello())
        XCTAssertNoThrow(try SyncHello.verify(greeting))
        XCTAssertThrowsError(try JSONDecoder().decode(BoardSyncRequest.self, from: greeting))
        XCTAssertThrowsError(try SyncHello.verify(nil))
        var receipt = BoardSyncReply(id: request.id, board: mac.syncSnapshot, conflicts: [])
        receipt.version = nil
        XCTAssertThrowsError(try phone.applyPhoneSync(receipt, for: request))
        XCTAssertEqual(try phone.preparePhoneSync(), request)
        XCTAssertEqual(phone.todos.count, 1)
    }

    func testConversionPreservesIdentityOrderSearchAndUndo() throws {
        let repo = try board()
        let p = try repo.createProject(name: "项目", colorToken: "sage")
        let a = try repo.createIdea(text: "项目问答", source: .speech, projectID: p.id)
        let change = try repo.schedule([a], plan: plan)
        let item = try XCTUnwrap(repo.todos.first)
        XCTAssertEqual(item.id, a.id)
        XCTAssertEqual(item.sortIndex, a.sortIndex)
        XCTAssertEqual(item.projectID, a.projectID)
        XCTAssertEqual(item.originalText, a.text)
        XCTAssertEqual(repo.searchIdeas("问答"), [item])
        let export = try BoardExportSnapshot.read(repo.exportData(driftEnabled: false))
        XCTAssertEqual(export.ideas.first?.timeSlot, .morning)
        XCTAssertEqual(export.ideas.first?.reminderAt, date)
        XCTAssertThrowsError(try repo.softDeleteIdeas([a.id], in: p.id, ordinaryOnly: true))
        try repo.undoSchedule(change)
        XCTAssertEqual(repo.ideas, [a])
        XCTAssertThrowsError(try repo.undoSchedule(change))
        try repo.schedule([a], plan: plan)
        try repo.deleteProject(XCTUnwrap(repo.deletionRequest(for: p.id)))
        XCTAssertTrue(repo.todos.isEmpty)
        try repo.restoreProject(p.id)
        XCTAssertEqual(repo.todos.map(\.id), [a.id])
    }

    func testMergeIndependentTaskChangesAndMacText() throws {
        let phone = try board(), mac = try board()
        try phone.schedule([], plan: plan, newText: "原文")
        func sync() throws {
            let request = try phone.preparePhoneSync()
            try phone.applyPhoneSync(mac.acceptPhoneSync(request), for: request)
            XCTAssertTrue(try mac.syncJournal(host: true).conflicts.isEmpty)
        }
        try sync()
        let original = try XCTUnwrap(mac.todos.first)
        try mac.toggleDone(original)
        try mac.updateIdea(original.id, text: "Mac 续写", projectID: nil)
        var next = plan
        next.slot = .evening
        try phone.schedule(phone.todos, plan: next)
        try sync()
        XCTAssertEqual(phone.todos, mac.todos)
        XCTAssertTrue(try XCTUnwrap(phone.todos.first).completed)
        XCTAssertEqual(phone.todos.first?.text, "Mac 续写")
        XCTAssertEqual(phone.todos.first?.timeSlot, .evening)
        next.slot = .morning
        try phone.schedule(phone.todos, plan: next, now: date)
        next.slot = .afternoon
        try mac.schedule(mac.todos, plan: next, now: date.addingTimeInterval(2))
        try sync()
        XCTAssertEqual(phone.todos.first?.timeSlot, .afternoon)
    }

    func testFailedConversionAndUndoLeaveEntireSnapshotIntact() throws {
        var refuse = false
        let repo = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { context in
            if refuse { throw BoardRepositoryError.saveFailed }
            try context.save()
        }
        let a = try repo.createIdea(text: "保留原文", source: .typed, projectID: nil)
        let before = repo.syncSnapshot
        refuse = true
        XCTAssertThrowsError(try repo.schedule([a], plan: plan))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, before)
        refuse = false
        let action = try repo.schedule([a], plan: plan)
        let converted = repo.syncSnapshot
        refuse = true
        XCTAssertThrowsError(try repo.undoSchedule(action))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, converted)
        refuse = false
        try repo.toggleDone(XCTUnwrap(repo.todos.first))
        XCTAssertThrowsError(try repo.undoSchedule(action))
        XCTAssertTrue(try XCTUnwrap(repo.todos.first).completed)
    }

    func testFollowUpRepeatsOneExistingIdeaUntilDoneAndCanBeReopened() throws {
        let repo = try board()
        let cal = TodoPlan.calendar
        let start = try XCTUnwrap(TodoPlan.date("2026-12-14"))
        func day(_ n: Int) throws -> Date { try XCTUnwrap(cal.date(byAdding: .day, value: n, to: start)) }
        let p = try repo.createProject(name: "开发", colorToken: "clay")
        let idea = try repo.createIdea(text: "排查语音", source: .speech, projectID: p.id)
        let plan = TodoPlan(day: start, slot: .morning, reminder: nil, repeatDays: 1)
        let undo = try repo.schedule([idea], plan: plan)
        let item = try XCTUnwrap(repo.todos.first)
        XCTAssertEqual(item.id, idea.id)
        XCTAssertEqual(item.sortIndex, idea.sortIndex)
        XCTAssertEqual(item.projectID, p.id)
        XCTAssertEqual(item.source, .speech)
        XCTAssertTrue(repo.fixedTodos.isEmpty)
        XCTAssertEqual(repo.ideas.count, 1)
        for n in [0, 1, 7, 15] {
            let when = try day(n)
            XCTAssertEqual(repo.todos(on: when, today: when), [item])
        }
        XCTAssertTrue(try repo.todos(on: start, today: day(1)).isEmpty)
        try repo.toggleDone(item, now: day(15))
        XCTAssertTrue(try repo.todos(on: day(16), today: day(16)).isEmpty)
        XCTAssertTrue(try repo.todos(on: day(15), today: day(16)).first?.completed == true)
        XCTAssertThrowsError(try repo.undoSchedule(undo))
        try repo.toggleDone(XCTUnwrap(repo.todos.first), now: day(16))
        XCTAssertEqual(try repo.todos(on: day(16), today: day(16)).first?.id, idea.id)
        let exported = try BoardExportSnapshot.read(repo.exportData(driftEnabled: false))
        XCTAssertEqual(exported.ideas.first?.repeatDays, 1)
    }

    func testFollowUpEditsBatchUndoFailureAndNotifications() async throws {
        let repo = try board()
        let start = try XCTUnwrap(TodoPlan.date("2026-12-14"))
        let next = try XCTUnwrap(TodoPlan.date("2026-12-28"))
        let time = start.addingTimeInterval(9 * 3600)
        let center = FakeReminders()
        let a = try repo.createIdea(text: "跟进", source: .typed, projectID: nil)
        let b = try repo.createIdea(text: "检查", source: .typed, projectID: nil)
        var plan = TodoPlan(day: start, slot: .morning, reminder: time, repeatDays: 14)
        let batch = try repo.schedule([a, b], plan: plan)
        XCTAssertEqual(repo.todos.count, 2)
        try repo.undoSchedule(batch)
        XCTAssertTrue(repo.todos.isEmpty)
        try repo.schedule([a], plan: plan)
        XCTAssertTrue(repo.todos(on: start.addingTimeInterval(86400), today: start).isEmpty)
        XCTAssertEqual(repo.todos(on: next, today: start).first?.id, a.id)
        func refresh() async throws { try await TodoReminders.refresh(repo.todos, center: center, now: time.addingTimeInterval(1)) }
        try await refresh()
        XCTAssertEqual(center.records.values.min(), next.addingTimeInterval(9 * 3600))
        try repo.toggleDone(XCTUnwrap(repo.todos.first), now: start)
        try await refresh()
        XCTAssertTrue(center.records.isEmpty)
        try repo.toggleDone(XCTUnwrap(repo.todos.first), now: start)
        plan.repeatDays = 2
        plan.reminder = time.addingTimeInterval(3600)
        try repo.schedule(repo.todos, plan: plan)
        try await refresh()
        XCTAssertEqual(center.records.values.min(), plan.reminder)
        let before = repo.ideas
        plan.repeatDays = 0
        XCTAssertThrowsError(try repo.schedule(repo.todos, plan: plan))
        XCTAssertEqual(repo.ideas, before)
        plan.repeatDays = nil
        plan.reminder = nil
        try repo.schedule(repo.todos, plan: plan)
        XCTAssertNil(repo.todos.first?.fixed)
        try await refresh()
        XCTAssertTrue(center.records.isEmpty)
        XCTAssertTrue(repo.todos(on: next, today: start).isEmpty)
    }

    func testFollowUpSyncMergesMacCompletionWithPhoneIntervalAndSurvivesReopen() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        func open() throws -> BoardRepository {
            try BoardRepository(container: BoardRepository.makeContainer(storeURL: tmp.appendingPathComponent("Board.store")))
        }
        let phone = try open(), mac = try board()
        func exchange() throws {
            let req = try phone.preparePhoneSync()
            let reply = try mac.acceptPhoneSync(req)
            XCTAssertTrue(reply.conflicts.isEmpty)
            try phone.applyPhoneSync(reply, for: req)
        }
        var plan = TodoPlan(day: date, slot: .evening, reminder: date, repeatDays: 1)
        try phone.schedule([], plan: plan, newText: "跟进")
        try exchange()
        try mac.toggleDone(XCTUnwrap(mac.todos.first), now: date)
        plan.repeatDays = 7
        try phone.schedule(phone.todos, plan: plan)
        try exchange()
        let reopened = try open()
        XCTAssertEqual(reopened.syncSnapshot, mac.syncSnapshot)
        XCTAssertEqual(reopened.todos.first?.repeatDays, 7)
        XCTAssertTrue(reopened.todos.first?.completed == true)
        XCTAssertTrue(reopened.fixedTodos.isEmpty)
        XCTAssertTrue(reopened.todos(on: date.addingTimeInterval(7 * 86400), today: date).isEmpty)
    }

    func testPostponeKeepsClockAndIntervalAndRejectsStaleNotice() throws {
        let repo = try board()
        let monday = try XCTUnwrap(TodoPlan.date("2026-12-14"))
        let at = monday.addingTimeInterval(9 * 3600)
        try repo.schedule([], plan: TodoPlan(day: monday, slot: .morning, reminder: at, repeatDays: 2), newText: "跟进")
        let item = try XCTUnwrap(repo.todos.first)
        let notice = TodoNotice(id: UUID(), itemID: item.id, occurrence: at)
        XCTAssertTrue(notice.matches(item))
        XCTAssertFalse(notice.body(for: item, showText: false).contains("跟进"))
        XCTAssertEqual(notice.body(for: item, showText: true), "跟进")
        XCTAssertEqual(try TodoPlan.postponed(item, by: .later, now: at).reminder, at.addingTimeInterval(3600))
        let next = try TodoPlan.postponed(item, by: .monday, now: at)
        XCTAssertEqual(TodoPlan.key(next.day), "2026-12-21")
        XCTAssertEqual(next.repeatDays, 2)
        XCTAssertEqual(next.reminder, TodoPlan.moving(at, to: next.day))
        let undo = try repo.schedule([item], plan: next)
        XCTAssertFalse(notice.matches(try XCTUnwrap(repo.todos.first)))
        try repo.undoSchedule(undo)
        let restored = try XCTUnwrap(repo.todos.first)
        XCTAssertTrue(notice.matches(restored))
        try repo.toggleDone(restored)
        let done = try XCTUnwrap(repo.todos.first)
        XCTAssertFalse(notice.matches(done))
        XCTAssertThrowsError(try TodoPlan.postponed(done, by: .tomorrow))
    }

    func testTomorrowDoesNotTurnOnRemindersAndPreservesUndo() throws {
        let repo = try board()
        let start = try XCTUnwrap(TodoPlan.date("2026-12-31"))
        try repo.schedule([], plan: TodoPlan(day: start, slot: .evening, reminder: nil), newText: "读书")
        let item = try XCTUnwrap(repo.todos.first)
        let tomorrow = try TodoPlan.postponed(item, by: .tomorrow, now: start)
        XCTAssertNil(tomorrow.reminder)
        XCTAssertEqual(tomorrow.slot, .evening)
        let undo = try repo.schedule([item], plan: tomorrow)
        XCTAssertEqual(repo.todos.first?.plannedDate, "2027-01-01")
        try repo.undoSchedule(undo)
        XCTAssertEqual(repo.todos.first?.plannedDate, "2026-12-31")
    }

    func testRemindersOnlyForFutureActiveItemsAndNoStartupPrompt() async throws {
        let repo = try board()
        let center = FakeReminders()
        let now = date.addingTimeInterval(-100)
        func refresh() async throws { try await TodoReminders.refresh(repo.todos, center: center, now: now) }
        XCTAssertEqual(DaySlot.allCases.map(\.reminderHour), [nil, 9, 14, 19])
        try repo.schedule([], plan: plan, newText: "提醒")
        let original = try XCTUnwrap(repo.todos.first)
        try await refresh()
        try await refresh()
        XCTAssertEqual(center.writes, 1)
        XCTAssertEqual(center.records, [original.id: date])
        var changed = plan
        changed.reminder = date.addingTimeInterval(60)
        try repo.schedule([original], plan: changed)
        try await refresh()
        XCTAssertEqual(center.records[original.id], changed.reminder)
        try repo.toggleDone(XCTUnwrap(repo.todos.first))
        try await refresh()
        XCTAssertTrue(center.records.isEmpty)
        try repo.toggleDone(XCTUnwrap(repo.todos.first))
        try await refresh()
        XCTAssertEqual(center.records.count, 1)
        try repo.softDeleteIdea(original.id)
        try await refresh()
        XCTAssertTrue(center.records.isEmpty)
        try repo.restoreIdea(original.id)
        try await TodoReminders.refresh(repo.todos, center: center, now: date.addingTimeInterval(90))
        XCTAssertTrue(center.records.isEmpty)
        center.enabled = false
        do { try await refresh(); XCTFail("未报告权限失败") }
        catch { XCTAssertEqual(error as? BoardRepositoryError, .notificationsOff) }
        XCTAssertEqual(center.prompts, 0)
        XCTAssertEqual(repo.todos.count, 1)
    }
}

@MainActor
private final class FakeReminders: TodoReminderCenter {
    var records: [UUID: Date] = [:]
    var enabled = true
    var writes = 0
    var prompts = 0
    func allowed(request: Bool) async throws -> Bool {
        if request { prompts += 1 }
        return enabled
    }
    func pending(for todos: [IdeaRecord]) async -> [UUID: Date] { records }
    var horizon: Date?
    func updateCoverage(until date: Date?) async throws { horizon = date }
    func schedule(_ notice: TodoNotice, item: IdeaRecord) async throws {
        records[notice.id] = notice.time
        writes += 1
    }
    func cancel(_ ids: Set<UUID>) { for id in ids { records[id] = nil } }
}
