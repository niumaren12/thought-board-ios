import Foundation
import SwiftData
import XCTest
@testable import ThoughtBoard

final class BoardRepositoryTests: XCTestCase {
    /// 归类重试不重复计数，编辑保留中文原文和空白，移回画布后可再归类。
    @MainActor
    func testAssignmentIsIdempotentAndPreservesOriginalSpeech() throws {
        let store = try memoryStore()
        let project = try store.createProject(name: "  书房  ", colorToken: "terracotta")
        let other = try store.createProject(name: "书房", colorToken: "sand")
        let draftID = UUID()
        let raw = "  量一下书桌尺寸。\n再量墙面。  "
        let idea = try store.createIdea(text: raw, source: .speech, id: draftID)
        XCTAssertEqual(project.name, "书房")
        XCTAssertNotEqual(project.id, other.id)
        XCTAssertEqual(try store.createIdea(text: raw, source: .speech, id: draftID).id, idea.id)
        XCTAssertEqual(store.unassigned.count, 1)

        XCTAssertTrue(try store.assignIdea(idea.id, to: project.id))
        XCTAssertFalse(try store.assignIdea(idea.id, to: project.id))
        XCTAssertFalse(try store.assignIdea(idea.id, to: other.id))
        XCTAssertEqual(store.activeIdeas(in: project.id).map(\.id), [idea.id])
        XCTAssertTrue(store.unassigned.isEmpty)

        let edited = "修正尺寸\n📏"
        try store.updateIdea(idea.id, text: edited, projectID: other.id)
        XCTAssertTrue(store.activeIdeas(in: project.id).isEmpty)
        XCTAssertEqual(store.activeIdeas(in: other.id).first?.text, edited)
        XCTAssertEqual(store.activeIdeas(in: other.id).first?.originalText, raw)
        try store.moveToCanvas(idea.id)
        XCTAssertEqual(store.unassigned.first?.text, edited)
        XCTAssertEqual(store.unassigned.first?.id, idea.id)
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
        XCTAssertThrowsError(try store.moveToCanvas(idea.id))
        XCTAssertThrowsError(try store.deleteProjectKeepingIdeas(project.id)) { error in
            XCTAssertEqual(error as? BoardRepositoryError, .projectContainsDeletedIdeas(1))
        }

        try store.restoreIdea(idea.id)
        let restored = try XCTUnwrap(store.activeIdeas(in: project.id).first { $0.id == idea.id })
        XCTAssertEqual(restored.createdAt, idea.createdAt)
        XCTAssertEqual(restored.text, idea.text)
        try store.softDeleteIdea(idea.id)
        try store.permanentlyDeleteIdea(idea.id)
        XCTAssertTrue(store.deletedIdeas(in: project.id).isEmpty)
        XCTAssertEqual(store.activeIdeas(in: project.id).count, 1)

        try store.deleteProjectKeepingIdeas(project.id)
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertEqual(store.unassigned.map(\.id), [second.id])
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
        try store.softDeleteIdeas([first.id, second.id], in: project.id)
        XCTAssertEqual(store.deletedIdeas(in: project.id), deleted)
        try store.restoreIdea(first.id)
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
        try store.createIdea(text: "未归类", source: .typed)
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

    /// 首页撤销保留原正文、时间和标识，同一撤销最多恢复一份。
    @MainActor
    func testCanvasDeletionUndoAndEmptyInput() throws {
        let store = try memoryStore()
        XCTAssertThrowsError(try store.createIdea(text: " \n ", source: .typed))
        XCTAssertThrowsError(try store.createProject(name: " \n ", colorToken: "sand"))
        let idea = try store.createIdea(text: "  记一下  ", source: .typed)

        let undoRecord = try store.deleteUnassignedIdea(idea.id)
        XCTAssertTrue(store.ideas.isEmpty)
        try store.undoUnassignedDeletion(undoRecord)
        try store.undoUnassignedDeletion(undoRecord)
        XCTAssertEqual(store.unassigned, [idea])
        XCTAssertThrowsError(try store.updateIdea(idea.id, text: "\n", projectID: nil))
        XCTAssertEqual(store.unassigned, [idea])
    }

    /// 模拟保存失败，确保念头、项目及计数均保留在先前的已提交状态。
    @MainActor
    func testFailedSaveRollsBackModelAndPresentation() throws {
        enum ExpectedFailure: Error { case diskUnavailable }
        let container = try BoardRepository.makeContainer(inMemory: true)
        var failNext = false
        let store = try BoardRepository(container: container) { context in
            if failNext {
                failNext = false
                throw ExpectedFailure.diskUnavailable
            }
            try context.save()
        }
        let project = try store.createProject(name: "保留", colorToken: "sand")
        let idea = try store.createIdea(text: "原文", source: .typed)

        failNext = true
        XCTAssertThrowsError(try store.updateIdea(idea.id, text: "后续编辑", projectID: project.id)) { error in
            XCTAssertEqual(error as? BoardRepositoryError, .saveFailed)
        }
        XCTAssertEqual(store.unassigned, [idea])
        XCTAssertEqual(try BoardRepository(container: container).unassigned, [idea])

        XCTAssertTrue(try store.assignIdea(idea.id, to: project.id))
        let saved = store.activeIdeas(in: project.id)
        failNext = true
        XCTAssertThrowsError(try store.deleteProjectKeepingIdeas(project.id))
        XCTAssertEqual(store.projects, [project])
        XCTAssertEqual(store.activeIdeas(in: project.id), saved)
        XCTAssertEqual(try BoardRepository(container: container).activeIdeas(in: project.id), saved)
        try store.deleteProjectKeepingIdeas(project.id)
        XCTAssertEqual(store.unassigned.map(\.id), [idea.id])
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
        XCTAssertEqual(json["schemaVersion"] as? Int, 2)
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
