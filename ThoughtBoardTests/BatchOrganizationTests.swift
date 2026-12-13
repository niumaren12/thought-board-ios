import XCTest
import SwiftData
@testable import ThoughtBoard

@MainActor
final class BatchOrganizationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1700000000)
    private var plan: TodoPlan { TodoPlan(day: now, slot: .afternoon, reminder: now) }

    /// 同一个日历分组内有三种记录时，筛选和实际操作都只允许普通未归类念头。
    func testFiltersIgnoreTasksMemosAndTrashedItems() throws {
        let repo = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let first = try repo.createIdea(text: "待整理", source: .typed, projectID: nil)
        let other = try repo.createIdea(text: "已删除", source: .typed, projectID: nil)
        try repo.softDeleteIdea(other.id)
        try repo.schedule([], plan: plan, newText: "待办")
        let memo = try repo.saveMemo(nil, title: "标题", text: "正文", projectID: nil)
        let today = OrganizationList(ideas: repo.ideas, now: first.createdAt)
        XCTAssertEqual(today.all, [first])
        XCTAssertEqual(today.today, [first])
        XCTAssertTrue(today.old.isEmpty)
        let later = OrganizationList(ideas: repo.ideas, now: first.createdAt.addingTimeInterval(8 * 86400))
        XCTAssertEqual(later.old, [first])
        XCTAssertTrue(later.today.isEmpty)
        let task = try XCTUnwrap(repo.todos.first)
        let snapshot = repo.syncSnapshot
        XCTAssertThrowsError(try repo.organize([first, task], action: .trash))
        XCTAssertThrowsError(try repo.organize([memo], action: .trash))
        XCTAssertThrowsError(try MemoPreview([first, task]))
        XCTAssertThrowsError(try repo.schedule([first, memo], plan: plan))
        XCTAssertEqual(snapshot, repo.syncSnapshot)
    }

    /// 一次转换、一次撤销。保留全部原始 ID、排序、正文与来源，写入失败无部分结果。
    func testBatchConversionOneSaveAndAtomicUndo() throws {
        var saves = 0
        var refuse = false
        let repo = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { context in
            saves += 1
            if refuse { throw BoardRepositoryError.saveFailed }
            try context.save()
        }
        let a = try repo.createIdea(text: "去公园", source: .speech, projectID: nil)
        let b = try repo.createIdea(text: "去书店", source: .typed, projectID: nil)
        let before = repo.syncSnapshot
        saves = 0
        let action = try repo.schedule([a,b], plan: plan)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(Set(repo.todos.map(\.id)), [a.id,b.id])
        for item in [a,b] {
            let row = try XCTUnwrap(repo.todos.first { $0.id == item.id })
            XCTAssertEqual(row.sortIndex, item.sortIndex)
            XCTAssertEqual(row.text, item.text)
            XCTAssertEqual(row.originalText, item.originalText)
            XCTAssertEqual(row.timeSlot, .afternoon)
            XCTAssertEqual(row.reminderAt, now)
        }
        let converted = repo.syncSnapshot
        refuse = true
        XCTAssertThrowsError(try repo.undoSchedule(action))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, converted)
        refuse = false
        saves = 0
        try repo.undoSchedule(action)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(repo.syncSnapshot, before)
        refuse = true
        XCTAssertThrowsError(try repo.schedule([a,b], plan: plan))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, before)
    }

    /// 合并和撤销跨两端往返，重复请求只产生一条备忘录。
    func testBatchMergeRetriedAcrossMacAndUndo() throws {
        let phone = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        func retry() throws {
            let request = try phone.preparePhoneSync()
            let first = try mac.acceptPhoneSync(request)
            let second = try mac.acceptPhoneSync(request)
            XCTAssertEqual(first.board, second.board)
            XCTAssertTrue(second.conflicts.isEmpty)
            try phone.applyPhoneSync(second, for: request)
            XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        }
        let first = try phone.createIdea(text: "一", source: .typed, projectID: nil)
        let last = try phone.createIdea(text: "二", source: .typed, projectID: nil)
        let before = phone.syncSnapshot
        try retry()
        let preview = try MemoPreview([last, first])
        let undo = try phone.mergeMemo(preview, title: "合并")
        try retry()
        XCTAssertEqual(mac.memos.map(\.fullText), ["合并\n一\n二"])
        XCTAssertEqual(mac.deletedIdeas(in: nil).count, 2)
        try phone.undoMergeMemo(undo)
        try retry()
        XCTAssertEqual(mac.syncSnapshot, before)
    }

    func testConcurrentMacEditSurvivesBatchConversionAndBlocksUndo() throws {
        let phone = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        func exchange() throws {
            let request = try phone.preparePhoneSync()
            try phone.applyPhoneSync(mac.acceptPhoneSync(request), for: request)
        }
        let a = try phone.createIdea(text: "一", source: .typed, projectID: nil)
        let b = try phone.createIdea(text: "二", source: .typed, projectID: nil)
        try exchange()
        let undo = try phone.schedule([a,b], plan: plan)
        try mac.updateIdea(a.id, text: "电脑补写", projectID: nil)
        try exchange()
        XCTAssertTrue(try mac.syncJournal(host: true).conflicts.isEmpty)
        XCTAssertThrowsError(try phone.undoSchedule(undo))
        XCTAssertEqual(phone.todos.count, 2)
        XCTAssertEqual(phone.todos.first { $0.id == a.id }?.text, "电脑补写")
        XCTAssertEqual(mac.syncSnapshot, phone.syncSnapshot)
    }
}
