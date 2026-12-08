import Foundation
import SwiftData
import XCTest
@testable import ThoughtBoard

@MainActor
final class BoardStoreMigrationTests: XCTestCase {
    /// 保留含 WAL 的旧库，迁移有效念头、排序、回收站和待发送同步请求。
    func testCopiesLegacyStoreWithWALAndKeepsOriginalFiles() throws {
        try withStores { legacy, shared, defaults in
            let original = try repository(in: legacy)
            let project = try original.createProject(name: "保留归属", colorToken: "sage")
            let first = try original.createIdea(text: "先写", source: .speech, projectID: project.id)
            let second = try original.createIdea(text: "后写", source: .typed, projectID: project.id)
            let deleted = try original.createIdea(text: "移入回收站", source: .typed, projectID: project.id)
            try original.softDeleteIdea(deleted.id)
            try original.reorderIdeas([second.id, first.id], in: project.id)
            let pending = try original.preparePhoneSync()
            let names = ["Board.store", "Board.store-wal", "Board.store-shm"]
            let originalFiles = try names.map { try Data(contentsOf: legacy.appending(path: $0)) }
            XCTAssertGreaterThan(originalFiles[1].count, 32)

            try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
            let migrated = try open(legacy: legacy, shared: shared, defaults: defaults)
            XCTAssertEqual(migrated.syncSnapshot, original.syncSnapshot)
            XCTAssertEqual(migrated.activeIdeas(in: project.id).map(\.id), [second.id, first.id])
            XCTAssertEqual(try migrated.preparePhoneSync(), pending)
            XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appending(path: "Board.store").path))
            XCTAssertEqual(try names.map { try Data(contentsOf: legacy.appending(path: $0)) }, originalFiles)

            _ = try migrated.createIdea(text: "只写进共享库", source: .typed, projectID: nil)
            XCTAssertEqual(try open(legacy: legacy, shared: shared, defaults: defaults).syncSnapshot,
                           migrated.syncSnapshot)
            XCTAssertEqual(try repository(in: legacy).syncSnapshot, original.syncSnapshot)
        }
    }

    /// 新位置无法写入时在旧库继续保存，解除阻碍后把后来保存的数据一起迁移。
    func testFallsBackToLegacyWhenSharedDirectoryCannotBeWritten() throws {
        try withStores { legacy, shared, defaults in
            let original = try repository(in: legacy)
            let originalIdea = try original.createIdea(text: "原来的念头", source: .typed, projectID: nil)
            let blockedParent = shared.deletingLastPathComponent()
            try Data([0]).write(to: blockedParent)

            let fallback = try open(legacy: legacy, shared: shared, defaults: defaults)
            XCTAssertEqual(fallback.ideas.map(\.id), [originalIdea.id])
            let added = try fallback.createIdea(text: "迁移失败后写入", source: .typed, projectID: nil)
            XCTAssertTrue(try repository(in: legacy).ideas.contains { $0.id == added.id })
            XCTAssertFalse(FileManager.default.fileExists(atPath: shared.appending(path: "Board.store").path))

            try FileManager.default.removeItem(at: blockedParent)
            let migrated = try open(legacy: legacy, shared: shared, defaults: defaults)
            XCTAssertEqual(migrated.syncSnapshot, fallback.syncSnapshot)
        }
    }

    /// 共享目录非空但没有库时，保留目录内容并继续读写旧库。
    func testFallsBackToLegacyWhenSharedDirectoryIsNotEmptyAndHasNoStore() throws {
        try withStores { legacy, shared, defaults in
            let original = try repository(in: legacy)
            let project = try original.createProject(name: "原有项目", colorToken: "sage")
            _ = try original.createIdea(text: "原有念头", source: .typed, projectID: project.id)
            let snapshot = original.syncSnapshot
            let files = FileManager.default
            try files.createDirectory(at: shared, withIntermediateDirectories: true)
            let marker = shared.appending(path: "keep.txt")
            let markerContents = Data("已有文件".utf8)
            try markerContents.write(to: marker)
            let sharedStore = shared.appending(path: BoardRepository.storeFilename)

            XCTAssertFalse(files.fileExists(atPath: sharedStore.path))
            let fallback = try open(legacy: legacy, shared: shared, defaults: defaults)
            XCTAssertEqual(fallback.syncSnapshot, snapshot)

            _ = try fallback.createIdea(text: "回退后仍可保存", source: .typed, projectID: nil)
            XCTAssertEqual(try repository(in: legacy).syncSnapshot, fallback.syncSnapshot)
            XCTAssertEqual(try open(legacy: legacy, shared: nil, defaults: defaults).syncSnapshot,
                           fallback.syncSnapshot)
            XCTAssertEqual(try Data(contentsOf: marker), markerContents)
            XCTAssertFalse(files.fileExists(atPath: sharedStore.path))
        }
    }

    /// 共享库已有资料时保留该库；切换完成后无法访问共享库应提示重试。
    func testKeepsExistingSharedStoreAndDoesNotReopenLegacyAfterSwitch() throws {
        try withStores { legacy, shared, defaults in
            let original = try repository(in: legacy)
            _ = try original.createIdea(text: "旧备份", source: .typed, projectID: nil)
            let existing = try repository(in: shared)
            let sharedIdea = try existing.createIdea(text: "共享库当前内容", source: .typed, projectID: nil)
            let opened = try open(legacy: legacy, shared: shared, defaults: defaults)
            XCTAssertEqual(opened.ideas.map(\.id), [sharedIdea.id])

            XCTAssertThrowsError(try open(legacy: legacy, shared: nil, defaults: defaults)) {
                XCTAssertEqual($0 as? BoardRepositoryError, .storeUnavailable)
            }
            let missing = shared.deletingLastPathComponent().appending(path: "missing")
            XCTAssertThrowsError(try open(legacy: legacy, shared: missing, defaults: defaults)) {
                XCTAssertEqual($0 as? BoardRepositoryError, .storeUnavailable)
            }
            XCTAssertEqual(try repository(in: legacy).ideas.map(\.text), ["旧备份"])
        }
    }

    /// 独立容器共享文件，但快照只在刷新时采纳写入。刷新无变化时不增加版本。
    func testReloadReadsOtherContainerInsertsAndEdits() throws {
        try withStores { legacy, _, _ in
            let writer = try repository(in: legacy)
            let reader = try repository(in: legacy)
            let idea = try writer.createIdea(text: "另一个上下文新增", source: .typed, projectID: nil)
            XCTAssertTrue(reader.ideas.isEmpty)
            XCTAssertEqual(reader.contentRevision, 0)
            try reader.reload()
            XCTAssertEqual(reader.ideas.map(\.id), [idea.id])
            XCTAssertEqual(reader.contentRevision, 1)
            try reader.reload()
            XCTAssertEqual(reader.contentRevision, 1)

            try writer.updateIdea(idea.id, text: "另一个上下文续写", projectID: nil)
            try reader.reload()
            XCTAssertEqual(reader.ideas.map(\.text), ["另一个上下文续写"])
            XCTAssertEqual(reader.contentRevision, 2)
            try writer.softDeleteIdea(idea.id)
            try reader.reload()
            XCTAssertTrue(reader.activeIdeas(in: nil).isEmpty)
            XCTAssertEqual(reader.contentRevision, 3)
        }
    }

    private func repository(in directory: URL) throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeContainer(storeURL: directory.appending(path: "Board.store")))
    }

    private func open(legacy: URL, shared: URL?, defaults: UserDefaults) throws -> BoardRepository {
        try BoardRepository(container: BoardRepository.makeMigratingContainer(
            legacyDirectory: legacy, sharedDirectory: shared, defaults: defaults
        ))
    }

    /// 每个用例使用独立文件与迁移标记。
    private func withStores(_ run: (URL, URL, UserDefaults) throws -> Void) throws {
        let id = "thoughtboard-test-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appending(path: id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }
        try run(root.appending(path: "Legacy"), root.appending(path: "Group/ThoughtBoard"), defaults)
    }
}
