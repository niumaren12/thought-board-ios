import XCTest
import SwiftData
@testable import ThoughtBoard

@MainActor
final class FixedTodoTests: XCTestCase {
    private func date(_ key: String) throws -> Date { try XCTUnwrap(TodoPlan.date(key)) }

    /// 跨年、固定待办、重复到完成和单日待办的角标应与点开当天的列表相同。
    func testCalendarCountsAgreeWithDailyListAcrossYearBoundary() throws {
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let days = try ["2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"].map(date)
        let today = days[1]
        try r.saveFixed(nil, text: "每天", start: today, slot: .evening, settings: FixedSchedule())
        try r.schedule([], plan: .init(day: today, slot: .morning, repeatDays: 2), newText: "跟进")
        try r.schedule([], plan: .init(day: today, slot: .evening), newText: "单次")
        func verify(_ expected: [Int]) {
            let counts = r.pendingTodoCounts(on: days + [today], today: today)
            XCTAssertEqual(days.map { counts[TodoPlan.key($0), default: 0] }, expected)
            for day in days {
                XCTAssertEqual(counts[TodoPlan.key(day), default: 0],
                    r.todos(on: day, today: today).filter { !$0.marked(on: day) }.count)
            }
        }
        verify([0, 3, 1, 2])
        try r.toggleFixed(XCTUnwrap(r.fixedTodos.first), on: today, now: today)
        try r.toggleDone(XCTUnwrap(r.todos.first { $0.text == "跟进" }), now: today)
        try r.softDeleteIdea(XCTUnwrap(r.todos.first { $0.text == "单次" }).id)
        verify([0, 0, 1, 1])
    }

    func testPatternStartsOnLocalDateAndRespectsShortMonths() throws {
        let cal = TodoPlan.calendar
        func next(_ rule: FixedPattern, _ day: String, start: String = "2026-12-13") throws -> String {
            let result = try rule.next(from: date(day), start: date(start), calendar: cal)
            return TodoPlan.key(try XCTUnwrap(result))
        }
        XCTAssertEqual(try next(FixedPattern(), "2026-12-01"), "2026-12-13")
        XCTAssertEqual(try next(FixedPattern(frequency: .weekdays), "2026-12-13"), "2026-12-14")
        let weekly = FixedPattern(frequency: .weekly, weekdays: [1, 5])
        XCTAssertEqual(try next(weekly, "2026-12-15"), "2026-12-18")
        XCTAssertEqual(try next(weekly, "2026-12-19"), "2026-12-21")
        let monthly = FixedPattern(frequency: .monthly, monthDay: 31)
        XCTAssertEqual(try next(monthly, "2027-02-01"), "2027-02-28")
        XCTAssertEqual(try next(monthly, "2028-02-01"), "2028-02-29")
        XCTAssertEqual(try next(monthly, "2028-03-01"), "2028-03-31")
        XCTAssertEqual(try next(FixedPattern(frequency: .interval, interval: 3), "2026-12-14"), "2026-12-16")
        XCTAssertFalse(FixedPattern(frequency: .interval, interval: 0).valid)
        XCTAssertFalse(FixedPattern(frequency: .weekly, weekdays: []).valid)
    }

    func testOnlyCheckedDateCompletedAndHistorySurvivesDeleteAndReopen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func open() throws -> BoardRepository {
            try BoardRepository(container: BoardRepository.makeContainer(storeURL: dir.appendingPathComponent("Board.store")))
        }
        let r = try open()
        let start = try date("2026-12-12"), today = try date("2026-12-13"), next = try date("2026-12-14")
        try r.saveFixed(nil, text: "散步", start: start, slot: .evening, settings: FixedSchedule())
        XCTAssertTrue(r.todos(on: start, today: today).isEmpty)
        try r.toggleFixed(XCTUnwrap(r.fixedTodos.first), on: today)
        XCTAssertTrue(try XCTUnwrap(r.todos(on: today, today: today).first).marked(on: today))
        XCTAssertFalse(try XCTUnwrap(r.todos(on: next, today: today).first).marked(on: next))
        let checked = try XCTUnwrap(r.fixedTodos.first)
        try r.saveFixed(checked, text: "晨跑", start: next, slot: .morning, settings: FixedSchedule())
        try r.setFixedEnabled(XCTUnwrap(r.fixedTodos.first), false)
        XCTAssertTrue(r.todos(on: next, today: today).isEmpty)
        XCTAssertEqual(r.todos(on: today, today: today).count, 1)
        try r.setFixedEnabled(XCTUnwrap(r.fixedTodos.first), true)
        XCTAssertEqual(r.todos(on: next, today: today).first?.text, "晨跑")
        try r.deleteFixed(XCTUnwrap(r.fixedTodos.first))
        let after = try open()
        XCTAssertTrue(after.fixedTodos.isEmpty)
        XCTAssertTrue(after.todos(on: next, today: next).isEmpty)
        let mark = after.todos(on: today, today: next).first?.fixed?.marks["2026-12-13"]
        XCTAssertEqual(mark?.text, "散步")
        XCTAssertEqual(mark?.slot, .evening)
        let export = try BoardExportSnapshot.read(after.exportData(driftEnabled: true))
        XCTAssertEqual(export.ideas.count, 1)
        XCTAssertEqual(export.ideas.first?.fixed?.marks["2026-12-13"]?.text, "散步")
    }

    func testOfflineDifferentDaysAndPauseMergeAfterLostReceipt() throws {
        func make() throws -> BoardRepository {
            try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        }
        let phone = try make(), mac = try make()
        let first = try date("2026-12-13"), second = try date("2026-12-14")
        try phone.saveFixed(nil, text: "散步", start: first, slot: .evening, settings: FixedSchedule(minute: 1140))
        let request = try phone.preparePhoneSync()
        _ = try mac.acceptPhoneSync(request)
        let retry = try phone.preparePhoneSync()
        XCTAssertEqual(request.id, retry.id)
        try phone.applyPhoneSync(mac.acceptPhoneSync(retry), for: retry)
        try phone.toggleFixed(XCTUnwrap(phone.fixedTodos.first), on: first)
        try mac.toggleDone(XCTUnwrap(mac.fixedTodos.first), now: second)
        try mac.setFixedEnabled(XCTUnwrap(mac.fixedTodos.first), false)
        let update = try phone.preparePhoneSync()
        try phone.applyPhoneSync(mac.acceptPhoneSync(update), for: update)
        XCTAssertEqual(try mac.syncJournal(host: true).conflicts.count, 0)
        XCTAssertEqual(mac.ideas, phone.ideas)
        let merged = try XCTUnwrap(phone.fixedTodos.first)
        XCTAssertEqual(merged.fixed?.enabled, false)
        XCTAssertTrue(merged.marked(on: first))
        XCTAssertTrue(merged.marked(on: second))
        XCTAssertEqual(phone.ideas.count, 1)
    }

    func testFixedNotificationOffDoesNotPauseOrDropMarksAndOlderPeerCannotOverwrite() throws {
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let project = try r.createProject(name: "清单", colorToken: "clay")
        let today = try date("2026-12-13"), next = try date("2026-12-14")
        try r.saveFixed(nil, text: "散步", start: today, slot: .anytime, settings: FixedSchedule(minute: 900))
        let item = try XCTUnwrap(r.fixedTodos.first)
        XCTAssertThrowsError(try r.updateIdea(item.id, text: item.text, projectID: project.id))
        try r.toggleFixed(item, on: today)
        try r.saveFixed(XCTUnwrap(r.fixedTodos.first), text: item.text, start: today, slot: .evening, settings: FixedSchedule())
        let edited = try XCTUnwrap(r.fixedTodos.first)
        XCTAssertTrue(edited.scheduled(on: next))
        XCTAssertTrue(edited.marked(on: today))
        XCTAssertNil(edited.fixed?.minute)
        var older = try r.preparePhoneSync()
        older.version = 3
        let host = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        XCTAssertThrowsError(try host.acceptPhoneSync(older)) { XCTAssertEqual($0 as? BoardSyncError, .wrongVersion) }
        XCTAssertTrue(host.ideas.isEmpty)
    }

    func testFixedRejectsStaleEditsInvalidSchedulesAndRollsBack() throws {
        var failing = false
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { context in
            if failing { throw BoardRepositoryError.saveFailed }
            try context.save()
        }
        XCTAssertThrowsError(try r.saveFixed(nil, text: " ", start: .now, slot: .anytime, settings: FixedSchedule()))
        XCTAssertThrowsError(try r.saveFixed(nil, text: "A", start: .now, slot: .anytime, settings: FixedSchedule(minute: 1440)))
        XCTAssertTrue(r.ideas.isEmpty)
        try r.saveFixed(nil, text: "A", start: .now, slot: .anytime, settings: FixedSchedule())
        let a = try XCTUnwrap(r.fixedTodos.first)
        failing = true
        XCTAssertThrowsError(try r.toggleFixed(a, on: .now))
        XCTAssertEqual(r.ideas, [a])
        failing = false
        try r.setFixedEnabled(a, false)
        XCTAssertThrowsError(try r.deleteFixed(a))
        var broken = a
        broken.fixed?.pattern.interval = 0
        XCTAssertThrowsError(try BoardSyncSnapshot(ideas: [broken], projects: []).validate())
    }

    func testRemindersReconcileByDayWithoutDuplicatingOrPrompting() async throws {
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let center = FakeFixedCenter()
        let today = try date("2026-12-13")
        let time = today.addingTimeInterval(9 * 3600)
        try r.schedule([], plan: TodoPlan(day: today, slot: .anytime, reminder: time.addingTimeInterval(300)), newText: "普通")
        try r.saveFixed(nil, text: "散步", start: today, slot: .morning, settings: FixedSchedule(minute: 540))
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        let initial = center.dates
        XCTAssertEqual(initial.count, 60)
        XCTAssertEqual(center.horizon, initial.values.max())
        XCTAssertTrue(initial.values.contains(time))
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        XCTAssertEqual(center.writes, 60)
        try r.toggleFixed(XCTUnwrap(r.fixedTodos.first), on: today)
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        XCTAssertFalse(center.dates.values.contains(time))
        XCTAssertEqual(center.writes, 61)
        try r.setFixedEnabled(XCTUnwrap(r.fixedTodos.first), false)
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        XCTAssertEqual(center.dates.count, 1)
        XCTAssertNil(center.horizon)
        try r.setFixedEnabled(XCTUnwrap(r.fixedTodos.first), true)
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        XCTAssertEqual(center.dates.count, 60)
        try r.deleteFixed(XCTUnwrap(r.fixedTodos.first))
        try await TodoReminders.refresh(r.todos, center: center, now: today)
        XCTAssertEqual(Array(center.dates.values), [time.addingTimeInterval(300)])
        XCTAssertFalse(center.requested)
    }
}

@MainActor
private final class FakeFixedCenter: TodoReminderCenter {
    var dates = [UUID: Date]()
    var writes = 0
    var requested = false
    func allowed(request: Bool) async throws -> Bool { requested = requested || request; return true }
    func pending(for todos: [IdeaRecord]) async -> [UUID: Date] { dates }
    func cancel(_ ids: Set<UUID>) { ids.forEach { dates[$0] = nil } }
    var horizon: Date?
    func updateCoverage(until date: Date?) async throws { horizon = date }
    func schedule(_ notice: TodoNotice, item: IdeaRecord) async throws {
        dates[notice.id] = notice.time
        writes += 1
    }
}
