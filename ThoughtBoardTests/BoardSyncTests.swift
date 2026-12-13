import Foundation
import SwiftData
import XCTest
@testable import ThoughtBoard

@MainActor
final class BoardSyncTests: XCTestCase {
    /// 手机批量归类和 Mac 改正文可合并。撤销不能覆盖已同步的编辑；软删除和撤销可往返。
    func testOrganizationSyncRetainsMacEditAndRefusesStaleUndo() throws {
        let phone = try repository()
        let mac = try repository()
        let project = try phone.createProject(name: "书房", colorToken: "sage")
        let a = try phone.createIdea(text: "一", source: .typed, projectID: nil)
        let b = try phone.createIdea(text: "二", source: .typed, projectID: nil)
        let c = try phone.createIdea(text: "三", source: .typed, projectID: nil)
        let d = try phone.createIdea(text: "四", source: .typed, projectID: nil)
        try exchange(phone, mac)
        let undo = try phone.organize([a, b], action: .move(project.id))
        try mac.updateIdea(a.id, text: "Mac 续写", projectID: nil)
        try exchange(phone, mac)
        XCTAssertEqual(mac.activeIdeas(in: project.id).map(\.text), ["二", "Mac 续写"])
        XCTAssertThrowsError(try phone.undoOrganization(undo))
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        let deletion = try phone.organize([c, d], action: .trash)
        try exchange(phone, mac)
        XCTAssertTrue(mac.activeIdeas(in: nil).isEmpty)
        try phone.undoOrganization(deletion)
        try exchange(phone, mac)
        XCTAssertEqual(mac.activeIdeas(in: nil), [d, c])
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        XCTAssertTrue(try phone.syncJournal(host: false).conflicts.isEmpty)
        XCTAssertTrue(try mac.syncJournal(host: true).conflicts.isEmpty)
    }

    /// 跳过网络验证双向提交，沿用念头原始 ID、语音来源、顺序和归属。
    func testSeedAndRoundTripWithOriginalIdentity() throws {
        let phone = try repository()
        let mac = try repository()
        let project = try phone.createProject(name: "书房", colorToken: "sage")
        let initial = try phone.createIdea(text: "第一段", source: .speech, projectID: project.id)
        let removed = try phone.createIdea(text: "旧文", source: .typed, projectID: project.id)
        try phone.softDeleteIdea(removed.id)

        try exchange(phone, mac)
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        XCTAssertEqual(mac.ideas.first { $0.id == initial.id }?.originalText, "第一段")
        XCTAssertNotNil(mac.ideas.first { $0.id == removed.id }?.deletedAt)

        try mac.updateIdea(initial.id, text: "第一段\nMac 续写", projectID: project.id)
        let second = try mac.createIdea(text: "Mac 新念头", source: .typed, projectID: project.id)
        XCTAssertNotNil(try mac.reorderIdeas([initial.id, second.id], in: project.id))
        try exchange(phone, mac)
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
        XCTAssertEqual(phone.activeIdeas(in: project.id).map(\.id), [initial.id, second.id])
        XCTAssertEqual(phone.activeIdeas(in: project.id).first?.text, "第一段\nMac 续写")
    }

    /// 手机新增项目念头时不写旧槽位，Mac 可同时重排旧念头，合并后两端顺序一致。
    func testPhonePrependsWhileMacReordersWithoutConflicts() throws {
        let phone = try repository()
        let mac = try repository()
        let project = try phone.createProject(name: "共同项目", colorToken: "sage")
        let first = try phone.createIdea(text: "原第一条", source: .typed, projectID: project.id)
        let second = try phone.createIdea(text: "原第二条", source: .typed, projectID: project.id)
        try exchange(phone, mac)

        let fresh = try phone.createIdea(text: "手机新增", source: .typed, projectID: project.id)
        XCTAssertEqual(phone.activeIdeas(in: project.id), [fresh, second, first])
        XCTAssertNotNil(try mac.reorderIdeas([first.id, second.id], in: project.id))
        let reordered = mac.activeIdeas(in: project.id)
        let request = try phone.preparePhoneSync()
        let reply = try mac.acceptPhoneSync(request)
        XCTAssertTrue(reply.conflicts.isEmpty)
        try phone.applyPhoneSync(reply, for: request)
        XCTAssertEqual(phone.activeIdeas(in: project.id), [fresh] + reordered)
        XCTAssertEqual(phone.syncSnapshot, mac.syncSnapshot)
    }

    /// 两端离线新建可能分配同样的槽位，仍然保留两条并得出一致的顺序。
    func testIndependentNewIdeasWithSameSlotMergeWithoutConflicts() throws {
        let phone = try repository()
        let mac = try repository()
        let existing = try phone.createIdea(text: "共同旧念头", source: .typed, projectID: nil)
        try exchange(phone, mac)
        let mobile = try phone.createIdea(text: "手机新增", source: .typed, projectID: nil)
        let desktop = try mac.createIdea(text: "Mac 新增", source: .typed, projectID: nil)
        XCTAssertEqual(mobile.sortIndex, desktop.sortIndex)

        let request = try phone.preparePhoneSync()
        let reply = try mac.acceptPhoneSync(request)
        XCTAssertTrue(reply.conflicts.isEmpty)
        try phone.applyPhoneSync(reply, for: request)
        let order = phone.activeIdeas(in: nil)
        XCTAssertEqual(order, mac.activeIdeas(in: nil))
        XCTAssertEqual(Set(order.prefix(2).map(\.id)), [desktop.id, mobile.id])
        XCTAssertGreaterThanOrEqual(order[0].createdAt, order[1].createdAt)
        XCTAssertEqual(order.last, existing)
    }

    /// 快照按 ID 归一化，三方合并也能独立处理每一侧顺序不同的解码数据。
    func testSnapshotComparisonAndMergeAreIndependentOfInputOrder() throws {
        let repo = try repository()
        let project = try repo.createProject(name: "同步项目", colorToken: "sage")
        let another = try repo.createProject(name: "另一个项目", colorToken: "sand")
        let first = try repo.createIdea(text: "原正文", source: .typed, projectID: project.id)
        let second = try repo.createIdea(text: "另一条", source: .typed, projectID: project.id)
        let base = repo.syncSnapshot

        try repo.updateIdea(first.id, text: "手机续写", projectID: project.id)
        let incoming = repo.syncSnapshot
        try repo.updateIdea(first.id, text: first.text, projectID: project.id)
        XCTAssertNotNil(try repo.reorderIdeas([first.id, second.id], in: project.id))
        let current = repo.syncSnapshot

        struct WireSnapshot: Encodable {
            let ideas: [IdeaRecord]
            let projects: [ProjectRecord]
        }
        func reversedWire(_ snapshot: BoardSyncSnapshot) throws -> BoardSyncSnapshot {
            let data = try JSONEncoder().encode(WireSnapshot(ideas: Array(snapshot.ideas.reversed()),
                                                             projects: Array(snapshot.projects.reversed())))
            return try JSONDecoder().decode(BoardSyncSnapshot.self, from: data)
        }
        let permuted = try reversedWire(base)
        XCTAssertNotEqual(permuted.ideas.map(\.id), base.ideas.map(\.id))
        XCTAssertNotEqual(permuted.projects.map(\.id), base.projects.map(\.id))
        XCTAssertEqual(BoardSyncSnapshot(ideas: permuted.ideas, projects: permuted.projects), base)

        let canonical = try BoardSyncMerge.merge(base: base, incoming: incoming, current: current)
        let reordered = try BoardSyncMerge.merge(base: permuted, incoming: reversedWire(incoming),
                                                 current: reversedWire(current))
        XCTAssertTrue(canonical.conflicts.isEmpty)
        XCTAssertTrue(reordered.conflicts.isEmpty)
        XCTAssertEqual(reordered.board, canonical.board)
        XCTAssertEqual(Set(reordered.board.projects.map(\.id)), [project.id, another.id])
        XCTAssertEqual(reordered.board.ideas.first { $0.id == first.id }?.text, "手机续写")
        XCTAssertEqual(reordered.board.ideas.first { $0.id == first.id }?.sortIndex, 0)
        XCTAssertEqual(reordered.board.ideas.first { $0.id == second.id }?.sortIndex, 1)
    }

    /// 两边都是旧库时先报冲突，绝不能静默合并、覆盖或清空。
    func testFirstPairWithTwoPopulatedLibrariesChangesNeither() throws {
        let phone = try repository()
        let mac = try repository()
        _ = try phone.createIdea(text: "手机", source: .typed, projectID: nil)
        _ = try mac.createIdea(text: "电脑", source: .typed, projectID: nil)
        let request = try phone.preparePhoneSync()
        let reply = try mac.acceptPhoneSync(request)
        XCTAssertTrue(reply.requiresEmptyLibrary)
        XCTAssertThrowsError(try phone.applyPhoneSync(reply, for: request))
        XCTAssertEqual(phone.ideas.map(\.text), ["手机"])
        XCTAssertEqual(mac.ideas.map(\.text), ["电脑"])
    }

    /// 手机和 Mac 重开后仍使用冻结的请求和回执。等待回复期间的文字进入下一轮。
    func testLostReplyAfterReopenAndLaterLocalEdit() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let phoneURL = directory.appending(path: "phone.store")
        let macURL = directory.appending(path: "mac.store")
        let request: BoardSyncRequest
        let idea: IdeaRecord
        do {
            let phone = try repository(url: phoneURL)
            let mac = try repository(url: macURL)
            idea = try phone.createIdea(text: "先发到 Mac", source: .typed, projectID: nil)
            request = try phone.preparePhoneSync()
            _ = try mac.acceptPhoneSync(request)
            try phone.updateIdea(idea.id, text: "发送中再次编辑", projectID: nil)
        }
        let phone = try repository(url: phoneURL)
        let mac = try repository(url: macURL)
        XCTAssertEqual(try phone.preparePhoneSync(), request)
        try phone.applyPhoneSync(mac.acceptPhoneSync(request), for: request)
        XCTAssertEqual(mac.ideas.map(\.id), [idea.id])
        XCTAssertEqual(phone.ideas.map(\.text), ["发送中再次编辑"])
        try exchange(phone, mac)
        XCTAssertEqual(mac.ideas.map(\.text), ["发送中再次编辑"])
    }

    /// 删除保留，另一端的续写可以另存，重复回执不重复生成冲突。
    func testDeletionPreservesConflictTextAndAllowsCopy() throws {
        let phone = try repository()
        let mac = try repository()
        let idea = try phone.createIdea(text: "旧文", source: .typed, projectID: nil)
        try exchange(phone, mac)
        try mac.softDeleteIdea(idea.id)
        try phone.updateIdea(idea.id, text: "手机续写", projectID: nil)
        let request = try phone.preparePhoneSync()
        let first = try mac.acceptPhoneSync(request)
        let duplicate = try mac.acceptPhoneSync(request)
        XCTAssertEqual(first.conflicts, duplicate.conflicts)
        XCTAssertEqual(first.conflicts.count, 1)
        XCTAssertEqual(first.conflicts.first?.summaries.incoming, "手机续写")
        XCTAssertNotNil(mac.ideas.first?.deletedAt)
        try phone.applyPhoneSync(first, for: request)
        let conflict = try XCTUnwrap(first.conflicts.first)
        try mac.resolveSyncConflict(conflict.id, host: true, choice: .keepBoth)
        try exchange(phone, mac)
        XCTAssertEqual(phone.activeIdeas(in: nil).map(\.text), ["手机续写"])
        XCTAssertNotNil(phone.ideas.first { $0.id == idea.id }?.deletedAt)
        XCTAssertEqual(try phone.syncJournal(host: false).remoteConflictCount, 0)
    }

    /// 两端续写保留两份。Mac 保存失败时，回执和正文一同回滚。
    func testConcurrentTextEditsAndFailedReceipt() throws {
        let phone = try repository()
        var rejectsSave = false
        let mac = try BoardRepository(container: BoardRepository.makeContainer(inMemory: true)) {
            if rejectsSave { throw CocoaError(.fileWriteUnknown) }
            try $0.save()
        }
        let idea = try phone.createIdea(text: "旧文", source: .typed, projectID: nil)
        try exchange(phone, mac)
        try phone.updateIdea(idea.id, text: "手机续写", projectID: nil)
        try mac.updateIdea(idea.id, text: "Mac 续写", projectID: nil)
        let request = try phone.preparePhoneSync()
        rejectsSave = true
        XCTAssertThrowsError(try mac.acceptPhoneSync(request))
        XCTAssertEqual(mac.ideas.first?.text, "Mac 续写")
        XCTAssertTrue(try mac.syncJournal(host: true).conflicts.isEmpty)
        rejectsSave = false
        let reply = try mac.acceptPhoneSync(request)
        let conflict = try XCTUnwrap(reply.conflicts.first)
        XCTAssertEqual(conflict.summaries.current, "Mac 续写")
        XCTAssertEqual(conflict.summaries.incoming, "手机续写")
        try phone.applyPhoneSync(reply, for: request)
        try mac.resolveSyncConflict(conflict.id, host: true, choice: .useIncoming)
        try exchange(phone, mac)
        XCTAssertEqual(phone.ideas.map(\.text), ["手机续写"])
    }

    /// 用实际的 Bonjour 与加密连接验收，不接触系统钥匙串或在用数据库。
    func testBonjourTLSRoundTrip() async throws {
        guard ProcessInfo.processInfo.environment["THOUGHT_BOARD_TEST_LAN"] == "1" else {
            throw XCTSkip("此检查需要本机局域网监听权限。")
        }
        let phone = try repository()
        let mac = try repository()
        let hostSession = BoardSyncSession(repository: mac, host: true, persistsPairing: false)
        let phoneSession = BoardSyncSession(repository: phone, host: false, persistsPairing: false)
        defer { try? phoneSession.disconnect(); try? hostSession.disconnect() }
        let note = try phone.createIdea(text: "来自手机", source: .typed, projectID: nil)
        let code = try hostSession.pairingCode()
        try await waitForSync { hostSession.state == "等待 iPhone 同步" }
        try phoneSession.pairPhone(with: code)
        try await waitForSync { phoneSession.lastSync != nil }
        XCTAssertEqual(mac.ideas.map(\.id), [note.id])

        try mac.updateIdea(note.id, text: "Mac 接着写", projectID: nil)
        phoneSession.synchronize()
        try await waitForSync { phone.ideas.first?.text == "Mac 接着写" }
        XCTAssertEqual(mac.syncSnapshot, phone.syncSnapshot)
    }

    private func waitForSync(_ isReady: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<125 {
            if isReady() { return }
            try await Task.sleep(for: .milliseconds(80))
        }
        XCTFail("等待局域网同步超时")
        throw BoardSyncError.unavailable
    }

    /// 构建 15 只含两个旧模型，新增同步日志后旧数据仍可原位打开。
    func testOpensLegacyTwoModelStore() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "Board.store")
        let id = UUID()
        do {
            let schema = Schema([StoredIdea.self, StoredProject.self])
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let legacy = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(legacy)
            context.insert(StoredIdea(IdeaRecord(id: id, text: "旧库里的念头", originalText: nil, source: .typed,
                                                projectID: nil, deletedAt: nil, createdAt: .now, updatedAt: .now)))
            try context.save()
        }
        let opened = try repository(url: url)
        XCTAssertEqual(opened.ideas.map(\.id), [id])
        XCTAssertNil(try opened.syncJournal(host: false).base)
    }

    private func repository(url: URL? = nil) throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeContainer(inMemory: url == nil, storeURL: url))
    }

    private func exchange(_ phone: BoardRepository, _ mac: BoardRepository) throws {
        let request = try phone.preparePhoneSync()
        try phone.applyPhoneSync(mac.acceptPhoneSync(request), for: request)
    }
}
