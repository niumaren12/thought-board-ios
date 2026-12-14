import SwiftData
import XCTest
@testable import ThoughtBoard

@MainActor
final class CaptureRegressionTests: XCTestCase {
    /// 发包之后、收回执之前，由另一个容器写入。重开后两端必须各有一份。
    func testShortcutBetweenRequestAndReplySurvivesReopen() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Board.store")
        let phone = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let original = try phone.createIdea(text: "旧念头", source: .typed, projectID: nil)
        let request = try phone.preparePhoneSync()
        let reply = try mac.acceptPhoneSync(request)
        let inserted = try QuickCaptureStore.saveText("新的", id: UUID(), storeURL: url)
        try phone.applyPhoneSync(reply, for: request)
        let reopened = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
        XCTAssertEqual(reopened.ideas.map(\.id), [inserted.id, original.id])
        let resend = try reopened.preparePhoneSync()
        try reopened.applyPhoneSync(mac.acceptPhoneSync(resend), for: resend)
        XCTAssertEqual(mac.ideas.map(\.id), [inserted.id, original.id])
        XCTAssertTrue(try reopened.syncJournal(host: false).conflicts.isEmpty)
    }

    /// 停顿两边是两句完整的日程，不能因为只相差一个字就丢掉第一句。
    func testSeparateSentencesDifferingByOneCharacter() {
        var dictation = SpeechTranscript()
        dictation.update(.init(text: "周一开会。"))
        dictation.notePause()
        dictation.update(.init(text: "周二开会。"))
        XCTAssertEqual(dictation.text, "周一开会。周二开会。")
    }

    func testPrivateEditRecoveryAndRemoval() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = LocalEdits(directory: root)
        XCTAssertTrue(try first.ids().isEmpty)
        let board = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let idea = try board.createIdea(text: "原件", source: .typed, projectID: nil)
        let edit = LocalEdit(id: idea.id, original: idea, text: "离开前的修改", title: nil, projectID: nil)
        try first.save(edit)
        let reopened = LocalEdits(directory: root)
        XCTAssertEqual(try reopened.load(idea.id), edit)
        XCTAssertEqual(board.syncSnapshot.ideas, [idea])
        try reopened.remove(idea.id)
        XCTAssertNil(try first.load(idea.id))
    }

    func testStableTabsAndMultiWordSearch() throws {
        let board = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let a = try board.createProject(name: "小书房", colorToken: "sage")
        let b = try board.createProject(name: "周末", colorToken: "sage")
        let order = [a.id, b.id]
        XCTAssertEqual(ProjectTabs.sorted([b,a], order: order).map(\.id), order)
        XCTAssertEqual(ProjectTabs.move(b.id, to: a.id, in: order), [b.id,a.id])
        XCTAssertEqual(ProjectTabs.reconcile(order, with: [b.id]), order)
        let x = try board.createIdea(text: "周末 书房 Café", source: .typed, projectID: a.id)
        XCTAssertEqual(board.activeCounts[a.id], 1)
        XCTAssertEqual(board.searchIdeas("cafe 周末"), [x])
        XCTAssertTrue(board.searchIdeas("cafe 周一").isEmpty)
        try board.softDeleteIdea(x.id)
        XCTAssertNil(board.activeCounts[a.id])
        XCTAssertTrue(board.searchIdeas("cafe 周末").isEmpty)
    }

    func testIdleReplyKeepsLocalChangesAndDoesNotCommitRedundantJournal() throws {
        let phone = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true))
        try phone.createIdea(text: "原件", source: .typed, projectID: nil)
        let first = try phone.preparePhoneSync()
        try phone.applyPhoneSync(mac.acceptPhoneSync(first), for: first)
        let journal = try phone.syncJournal(host: false)
        let idle = try phone.preparePhoneSync()
        let answer = try mac.acceptPhoneSync(idle)
        let new = try phone.createIdea(text: "等待回包时写的", source: .typed, projectID: nil)
        let rev = phone.contentRevision
        try phone.applyPhoneSync(answer, for: idle)
        XCTAssertEqual(phone.contentRevision, rev)
        XCTAssertEqual(try phone.syncJournal(host: false).lastSync, journal.lastSync)
        let next = try phone.preparePhoneSync()
        try phone.applyPhoneSync(mac.acceptPhoneSync(next), for: next)
        XCTAssertEqual(mac.activeIdeas(in: nil).first, new)
        XCTAssertEqual(mac.syncSnapshot, phone.syncSnapshot)
    }

    func testSearchMoveCannotOverwriteAnotherEditAndCacheSurvivesFailedInsert() throws {
        var failNext = false
        let board = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) { db in
            if failNext { throw BoardRepositoryError.saveFailed }
            try db.save()
        }
        let project = try board.createProject(name: "工作", colorToken: "sage")
        let item = try board.createIdea(text: "记录", source: .typed, projectID: nil)
        XCTAssertEqual(board.activeIdeas(in: nil), [item])
        let before = board.syncSnapshot
        let rev = board.contentRevision
        failNext = true
        XCTAssertThrowsError(try board.createIdea(text: "模拟失败", source: .typed, projectID: nil))
        XCTAssertEqual(board.contentRevision, rev)
        XCTAssertEqual(board.syncSnapshot, before)
        XCTAssertEqual(board.activeIdeas(in: nil), [item])
        failNext = false
        try board.updateIdea(item.id, text: "修改后的记录", projectID: nil)
        XCTAssertThrowsError(try board.moveSearchResult(item, to: project.id))
        try board.moveSearchResult(XCTUnwrap(board.searchIdeas("记录").first), to: project.id)
        XCTAssertEqual(board.activeIdeas(in: project.id).first?.text, "修改后的记录")
        XCTAssertEqual(board.activeCounts[project.id], 1)
        XCTAssertTrue(board.activeIdeas(in: nil).isEmpty)
        try board.reload()
        XCTAssertEqual(board.syncSnapshot.ideas.first?.projectID, project.id)
    }

    /// 用独立内存库测日常新建和连续读取，排除造数、首次打开的时间。
    func testBoardSamples() throws {
        guard ProcessInfo.processInfo.environment["BOARD_BENCH"] == "1" else { return }
        for size in [1000, 5000, 10000] {
            let db = try BoardRepository.makeContainer(inMemory: true)
            let context = ModelContext(db)
            let now = Date()
            let projects = (1...50).map { StoredProject(name: "项目\($0)", colorToken: "sage", now: now, id: UUID()) }
            for p in projects { context.insert(p) }
            for n in 0..<size {
                let item = IdeaRecord(id: UUID(), text: "样本 \(n)", originalText: nil, source: .typed,
                                      projectID: n.isMultiple(of: 2) ? nil : projects[(n/2)%50].id, deletedAt: nil,
                                      createdAt: now.addingTimeInterval(Double(-n)), updatedAt: now, sortIndex: nil)
                context.insert(StoredIdea(item))
            }
            try context.save()
            let board = try BoardRepository(container: db)
            var create = [Double](), read = [Double]()
            for n in 1...5 {
                let start = ProcessInfo.processInfo.systemUptime
                try board.createIdea(text: "写入", source: .typed, projectID: nil)
                let saved = ProcessInfo.processInfo.systemUptime
                create.append((saved-start)*1000)
                for _ in 0..<10 { XCTAssertEqual(board.activeIdeas(in: nil).count, size/2+n) }
                read.append((ProcessInfo.processInfo.systemUptime-saved)*100)
            }
            print("BOARD_BENCH rows=\(size) create_ms=\(create.sorted()[2]) read_ms=\(read.sorted()[2])")
        }
    }
}
