import Foundation

@MainActor
enum QuickCaptureStore {
    /// 只写已由主应用准备好的共享库，复用念头 ID 去重和保存规则。
    @discardableResult
    static func saveText(_ text: String, id: UUID, storeURL: URL?) throws -> IdeaRecord {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BoardRepositoryError.blankIdea
        }
        guard let storeURL, FileManager.default.fileExists(atPath: storeURL.path) else {
            throw BoardRepositoryError.storeUnavailable
        }

        let repository: BoardRepository
        do {
            repository = try BoardRepository(container: BoardRepository.makeContainer(storeURL: storeURL))
        } catch {
            throw BoardRepositoryError.storeUnavailable
        }
        return try repository.createIdea(text: text, source: .typed, projectID: nil, id: id)
    }
}
