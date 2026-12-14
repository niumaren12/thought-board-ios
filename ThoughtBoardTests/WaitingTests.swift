import XCTest
import SwiftData
@testable import ThoughtBoard

@MainActor
final class WaitingTests: XCTestCase {
    func testWaitingIsProjectSpecificAndSurvivesReopen() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        func open() throws -> BoardRepository {
            try BoardRepository(container: BoardRepository.makeContainer(storeURL: tmp.appendingPathComponent("Board.store")))
        }
        let r = try open()
        let project = try r.createProject(name: "清单", colorToken: "clay")
        let other = try r.createProject(name: "其他", colorToken: "sand")
        let one = try r.createIdea(text: "保留", source: .typed, projectID: project.id)
        let two = try r.createIdea(text: "暂存", source: .speech, projectID: project.id)
        let three = try r.createIdea(text: "另存", source: .typed, projectID: project.id)
        let removed = try r.createIdea(text: "删除", source: .typed, projectID: project.id)
        try r.softDeleteIdea(removed.id)
        let ranks = r.ideas.map(\.sortIndex)
        _ = try r.setWaiting(two, waiting: true)
        XCTAssertEqual(r.ideas.map(\.sortIndex), ranks)
        XCTAssertEqual(r.copyText(for: project), "清单\n\n1. 另存\n\n2. 保留")
        let after = try open()
        XCTAssertEqual(after.activeIdeas(in: project.id).map(\.id), [three.id, one.id, two.id])
        XCTAssertEqual(after.copyContent(for: project, scope: .all).text,
                       "清单\n\n1. 另存\n\n2. 保留\n\n［等等］暂存\n\n3. ［已删除］删除")
        let backup = try BoardExportSnapshot.read(after.exportData(driftEnabled: false))
        XCTAssertTrue(backup.ideas.contains { $0.id == two.id && $0.isWaiting })
        try after.softDeleteIdea(two.id)
        try after.restoreIdea(two.id)
        XCTAssertEqual(after.copyContent(for: project, scope: .active).count, 2)
        try after.updateIdea(two.id, text: "暂存", projectID: other.id)
        XCTAssertEqual(after.copyText(for: other), "其他\n\n1. 暂存")
    }

    func testDeleteAllRechecksWaitingAtConfirmationAndNeverDeletesProtectedRows() throws {
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let p = try r.createProject(name: "清单", colorToken: "sand")
        let a = try r.createIdea(text: "正文", source: .typed, projectID: p.id)
        let b = try r.createIdea(text: "暂留", source: .typed, projectID: p.id)
        let ids = Set([a.id, b.id])
        _ = try r.setWaiting(b, waiting: true)
        let before = r.ideas
        // 确认期间另一端把已选念头移入等等，不能继续执行旧删除请求。
        XCTAssertThrowsError(try r.softDeleteIdeas(ids, in: p.id, protectWaiting: true))
        XCTAssertEqual(r.ideas, before)
        XCTAssertThrowsError(try r.softDeleteIdeas(ids, in: p.id, ordinaryOnly: true))
        XCTAssertEqual(before, r.ideas)
        try r.softDeleteIdeas([a.id], in: p.id, ordinaryOnly: true)
        XCTAssertEqual(r.activeIdeas(in: p.id).map(\.id), [b.id])
        XCTAssertTrue(r.activeIdeas(in: p.id).first?.isWaiting == true)
        try r.restoreIdea(a.id)
        XCTAssertEqual(r.copyText(for: p), "清单\n\n1. 正文")
    }

    func testBatchDeleteProtectsOtherKindsAndRejectsChangesAfterConfirmation() throws {
        let board = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let project = try board.createProject(name: "家", colorToken: "sage")
        let idea = try board.createIdea(text: "窗帘", source: .typed, projectID: project.id)
        let memo = try board.saveMemo(nil, title: "清单", text: "窗户", projectID: project.id)
        let confirmed = [idea.id: idea, memo.id: memo]
        try board.schedule([idea], plan: TodoPlan(day: .now, slot: .morning, reminder: nil))
        let ids = Set(confirmed.keys)
        XCTAssertThrowsError(try board.softDeleteIdeas(ids, in: project.id, protectWaiting: true, confirmed: confirmed))
        XCTAssertThrowsError(try board.softDeleteIdeas(ids, in: project.id, ordinaryOnly: true))
        let visible = board.activeIdeas(in: project.id)
        XCTAssertEqual(visible.count, 2)
        let reviewed = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        try board.softDeleteIdeas(ids, in: project.id, protectWaiting: true, confirmed: reviewed)
        XCTAssertEqual(board.deletedIdeas(in: project.id).count, 2)
    }

    func testWaitingRollbackReorderAndUndo() throws {
        var fail = false
        let r = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { context in
            if fail { throw BoardRepositoryError.saveFailed }
            try context.save()
        }
        let p = try r.createProject(name: "单", colorToken: "sand")
        let a = try r.createIdea(text: "甲", source: .typed, projectID: p.id)
        let b = try r.createIdea(text: "乙", source: .typed, projectID: p.id)
        let original = r.syncSnapshot
        fail = true
        XCTAssertThrowsError(try r.setWaiting(a, waiting: true))
        try r.reload()
        XCTAssertEqual(r.syncSnapshot, original)
        fail = false
        let undo = try r.setWaiting(a, waiting: true)
        XCTAssertTrue(try r.undoIdeaOrder(undo))
        XCTAssertEqual(r.syncSnapshot, original)
        _ = try r.setWaiting(a, waiting: true)
        _ = try r.setWaiting(b, waiting: true)
        let reordered = try XCTUnwrap(r.reorderIdeas([a.id, b.id], in: p.id))
        XCTAssertEqual(r.activeIdeas(in: p.id).map(\.id), [a.id, b.id])
        XCTAssertTrue(try r.undoIdeaOrder(reordered))
        XCTAssertEqual(r.copyText(for: p), "单")
    }

    func testWaitingSyncPreservesParallelTextEdit() throws {
        let phone = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        func exchange() throws {
            let request = try phone.preparePhoneSync()
            let response = try mac.acceptPhoneSync(request)
            XCTAssertTrue(response.conflicts.isEmpty)
            try phone.applyPhoneSync(response, for: request)
        }
        let p = try phone.createProject(name: "单", colorToken: "clay")
        let a = try phone.createIdea(text: "旧", source: .typed, projectID: p.id)
        try exchange()
        _ = try phone.setWaiting(a, waiting: true)
        try mac.updateIdea(a.id, text: "新", projectID: p.id)
        try exchange()
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        XCTAssertEqual(mac.copyText(for: p), "单")
        let saved = try XCTUnwrap(mac.ideas.first)
        _ = try mac.setWaiting(saved, waiting: false)
        try exchange()
        XCTAssertEqual(phone.copyText(for: p), "单\n\n1. 新")
    }
}
