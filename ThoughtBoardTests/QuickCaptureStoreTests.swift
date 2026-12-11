import Foundation
import XCTest
@testable import ThoughtBoard

@MainActor
final class QuickCaptureStoreTests: XCTestCase {
    /// 后台文字念头保存为未归类的文字，另开容器仍能读到。
    func testSavesTypedThoughtWithOriginalIDAndCurrentTime() throws {
        try withStore { url in
            let id = UUID()
            let existing = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
                .createIdea(text: "先在 App 里记下", source: .typed, projectID: nil)
            let before = Date()
            let text = "  手机里想到的事  "
            let saved = try QuickCaptureStore.saveText(text, id: id, storeURL: url)
            let board = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
            XCTAssertEqual(board.activeIdeas(in: nil), [saved, existing])
            XCTAssertEqual(saved.id, id)
            XCTAssertEqual(saved.text, text)
            XCTAssertEqual(saved.source, .typed)
            XCTAssertNil(saved.projectID)
            XCTAssertGreaterThanOrEqual(saved.createdAt, before)
            XCTAssertLessThanOrEqual(saved.createdAt, Date())
        }
    }

    /// 空白输入返回现有的提示，且不保存空念头。
    func testRejectsBlankText() throws {
        try withStore { url in
            XCTAssertThrowsError(try QuickCaptureStore.saveText(" \n\t", id: UUID(), storeURL: url)) {
                XCTAssertEqual($0 as? BoardRepositoryError, .blankIdea)
            }
            let board = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
            XCTAssertTrue(board.ideas.isEmpty)
        }
    }

    /// 同一请求重复执行只保留一条，新请求可以记录一模一样的文字。
    func testRetryDoesNotDuplicateButSeparateRequestCanRecordSameText() throws {
        try withStore { url in
            let id = UUID()
            let first = try QuickCaptureStore.saveText("重复文字", id: id, storeURL: url)
            XCTAssertEqual(try QuickCaptureStore.saveText("重复文字", id: id, storeURL: url), first)
            let second = try QuickCaptureStore.saveText("重复文字", id: UUID(), storeURL: url)
            let board = try BoardRepository(container: BoardRepository.makeContainer(storeURL: url))
            XCTAssertEqual(board.activeIdeas(in: nil), [second, first])
            XCTAssertEqual(try QuickCaptureStore.saveText("重试首条", id: id, storeURL: url), first)
            try board.reload()
            XCTAssertEqual(board.activeIdeas(in: nil), [second, first])
        }
    }

    /// 快捷指令不抢先创建共享库，主 App 仍负责旧数据迁移。
    func testRequiresPreparedSharedStore() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: "Board.store")
        XCTAssertThrowsError(try QuickCaptureStore.saveText("稍后再记", id: UUID(), storeURL: url)) {
            XCTAssertEqual($0 as? BoardRepositoryError, .storeUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    private func withStore(_ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Board.store")
        _ = try BoardRepository.makeContainer(storeURL: url)
        try run(url)
    }
}
