import XCTest
import SwiftData
@testable import ThoughtBoard

@MainActor
final class MemoTests: XCTestCase {
    private func board() throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
    }

    func testP3StoreUpgradePreservesPlansAndFrozenRequest() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/fixtures/P3.store")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Board.store")
        try FileManager.default.copyItem(at: fixture, to: file)
        let expected = try JSONDecoder().decode(BoardSyncRequest.self, from: Data(contentsOf: fixture.appendingPathExtension("expected")))
        let old = try BoardExportSnapshot.read(Data(contentsOf: fixture.appendingPathExtension("export")))
        XCTAssertEqual(old.schemaVersion, 3)
        XCTAssertEqual(expected.version, 2)
        XCTAssertEqual(old.ideas.count, 2)
        let repo = try BoardRepository(container: BoardRepository.makeContainer(storeURL: file))
        XCTAssertEqual(repo.syncSnapshot, expected.phone)
        XCTAssertEqual(repo.todos.filter(\.completed).count, 1)
        XCTAssertEqual(repo.todos.compactMap(\.reminderAt).count, 1)
        let mac = try board()
        XCTAssertThrowsError(try mac.acceptPhoneSync(expected))
        let pending = try repo.preparePhoneSync()
        XCTAssertEqual(pending.id, expected.id)
        XCTAssertEqual(pending.version, SyncHello.current)
        try repo.applyPhoneSync(mac.acceptPhoneSync(pending), for: pending)
        XCTAssertEqual(mac.syncSnapshot, expected.phone)
    }

    func testMemoSaveSearchExportAndStaleEditor() throws {
        let repo = try board()
        let p = try repo.createProject(name: "房子", colorToken: "sage")
        let memo = try repo.saveMemo(nil, title: " ÉCO 窗台 ", text: "买花\n看尺寸", projectID: p.id)
        XCTAssertEqual(repo.memos, [memo])
        XCTAssertEqual(repo.searchIdeas("eco"), [memo])
        XCTAssertEqual(repo.searchIdeas("看尺"), [memo])
        XCTAssertTrue(repo.copyText(for: p).contains("ÉCO 窗台\n买花\n看尺寸"))
        let saved = try repo.saveMemo(memo, title: "", text: "新正文\n尺寸", projectID: nil)
        XCTAssertEqual(saved.memoTitle, "新正文")
        XCTAssertNil(saved.title)
        XCTAssertThrowsError(try repo.saveMemo(memo, title: "旧窗口", text: "不能覆盖", projectID: nil))
        XCTAssertThrowsError(try repo.saveMemo(saved, title: "仅标题", text: " ", projectID: nil))
        XCTAssertEqual(repo.memos, [saved])
        let export = try BoardExportSnapshot.read(repo.exportData(driftEnabled: true))
        XCTAssertEqual(export.schemaVersion, 6)
        XCTAssertEqual(export.ideas.first?.entryKind, .memo)
        XCTAssertEqual(export.ideas.first?.text, saved.text)
        try repo.softDeleteIdea(saved.id)
        XCTAssertTrue(repo.searchIdeas("新正文").isEmpty)
        try repo.restoreIdea(saved.id)
        XCTAssertEqual(repo.memos.first?.text, saved.text)
    }

    func testMemoPreviewOrderMergeUndoAndEditedProtection() throws {
        let repo = try board()
        let early = try repo.createIdea(text: "第一行\n仍是第一条", source: .speech, projectID: nil)
        let late = try repo.createIdea(text: "第二条", source: .typed, projectID: nil)
        let before = repo.syncSnapshot
        let preview = try MemoPreview([late, early])
        XCTAssertEqual(preview.text, "第一行\n仍是第一条\n第二条")
        let undo = try repo.mergeMemo(preview, title: "合集")
        XCTAssertEqual(repo.memos.first?.mergedCount, 2)
        XCTAssertEqual(repo.memos.first?.text, preview.text)
        XCTAssertEqual(Set(repo.deletedIdeas(in: nil).map(\.id)), [early.id, late.id])
        try repo.undoMergeMemo(undo)
        XCTAssertEqual(repo.syncSnapshot, before)
        let next = try repo.mergeMemo(preview, title: "合集")
        try repo.saveMemo(next.memo, title: "继续", text: "已经续写", projectID: nil)
        XCTAssertThrowsError(try repo.undoMergeMemo(next))
        XCTAssertEqual(repo.memos.first?.text, "已经续写")
        XCTAssertEqual(repo.deletedIdeas(in: nil).count, 2)
    }

    func testMergeAndUndoRollbackAndRejectStaleSelection() throws {
        var fail = false
        let repo = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { context in
            if fail { throw BoardRepositoryError.saveFailed }
            try context.save()
        }
        let a = try repo.createIdea(text: "一", source: .typed, projectID: nil)
        let b = try repo.createIdea(text: "二", source: .typed, projectID: nil)
        XCTAssertThrowsError(try MemoPreview([a, a]))
        let preview = try MemoPreview([a, b])
        let before = repo.syncSnapshot
        fail = true
        XCTAssertThrowsError(try repo.mergeMemo(preview, title: "示例"))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, before)
        fail = false
        let change = try repo.mergeMemo(preview, title: "")
        let merged = repo.syncSnapshot
        fail = true
        XCTAssertThrowsError(try repo.undoMergeMemo(change))
        try repo.reload()
        XCTAssertEqual(repo.syncSnapshot, merged)
        fail = false
        try repo.undoMergeMemo(change)
        try repo.updateIdea(a.id, text: "变更", projectID: nil)
        XCTAssertThrowsError(try repo.mergeMemo(preview, title: ""))
        XCTAssertEqual(repo.allActiveIdeas.count, 2)
    }

    func testMemoFailureRetainsSavedTitleAndBodyAfterReopen() throws {
        let container = try BoardRepository.makeContainer(inMemory: true)
        let memo = try BoardRepository(container: container).saveMemo(nil, title: "标题", text: "原稿", projectID: nil)
        let broken = try BoardRepository(container: container) { _ in throw BoardRepositoryError.saveFailed }
        XCTAssertThrowsError(try broken.saveMemo(memo, title: "新标题", text: "续写", projectID: nil))
        let reopened = try BoardRepository(container: container)
        XCTAssertEqual(reopened.memos, [memo])
    }

    func testMemoTaskKeepsSourceAndProject() throws {
        let repo = try board()
        let p = try repo.createProject(name: "房子", colorToken: "clay")
        let memo = try repo.saveMemo(nil, title: "买花", text: "准备花盆", projectID: p.id)
        let change = try repo.schedule([], plan: TodoPlan(day: .now, slot: .morning),
                                       newText: memo.memoTitle, projectID: memo.projectID)
        XCTAssertEqual(repo.todos.first?.text, "买花")
        XCTAssertEqual(repo.todos.first?.projectID, p.id)
        XCTAssertEqual(repo.memos, [memo])
        try repo.undoSchedule(change)
        XCTAssertEqual(repo.ideas, [memo])
    }

    func testIndependentTitleAndTextMergeAndConflict() throws {
        let phone = try board(), mac = try board()
        func exchange() throws {
            let sent = try phone.preparePhoneSync()
            try phone.applyPhoneSync(mac.acceptPhoneSync(sent), for: sent)
        }
        let memo = try phone.saveMemo(nil, title: "标题", text: "正文", projectID: nil)
        try exchange()
        try phone.saveMemo(memo, title: "手机标题", text: memo.text, projectID: nil)
        try mac.saveMemo(memo, title: "标题", text: "电脑修改", projectID: nil)
        try exchange()
        XCTAssertEqual(phone.memos.first?.fullText, "手机标题\n电脑修改")
        XCTAssertTrue(try mac.syncJournal(host: true).conflicts.isEmpty)
        let new = try XCTUnwrap(phone.memos.first)
        try phone.saveMemo(new, title: "手机", text: new.text, projectID: nil)
        try mac.saveMemo(new, title: "电脑", text: "仅在电脑补写", projectID: nil)
        try exchange()
        let conflict = try XCTUnwrap(mac.syncJournal(host: true).conflicts.first)
        XCTAssertTrue(conflict.summaries.current.contains("电脑"))
        XCTAssertTrue(conflict.summaries.incoming.contains("手机"))
        try mac.resolveSyncConflict(conflict.id, host: true, choice: .keepBoth)
        XCTAssertEqual(Set(mac.memos.compactMap(\.title)), ["手机", "电脑"])
        XCTAssertEqual(Set(mac.memos.map(\.text)), ["仅在电脑补写"])
    }
}
