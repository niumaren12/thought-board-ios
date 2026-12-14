import Foundation

/// 尚未点完成的修改与打开编辑器时的原件一起保存。恢复时仍以原件检测冲突。
struct LocalEdit: Codable, Equatable {
    let id: UUID
    let original: IdeaRecord?
    let text: String
    let title: String?
    let projectID: UUID?
}

/// 设备私有的临时文本，独立于共享库、导出和同步。不在文件名里放正文。
struct LocalEdits {
    let directory: URL

    /// 每条草稿独立原子替换。解码失败保留原件，由调用方提示处理。
    func save(_ edit: LocalEdit) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(edit)
        #if os(iOS)
        try data.write(to: url(edit.id), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url(edit.id), options: .atomic)
        #endif
    }

    func load(_ id: UUID) throws -> LocalEdit? {
        do {
            let edit = try JSONDecoder().decode(LocalEdit.self, from: Data(contentsOf: url(id)))
            guard edit.id == id, edit.original == nil || edit.original?.id == id else {
                throw BoardRepositoryError.invalidIdeaState
            }
            return edit
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    /// 文件不存在时也视为已经清理。
    func remove(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: url(id)) }
        catch CocoaError.fileNoSuchFile { return }
    }

    func ids() throws -> [UUID] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
                .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    private func url(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".json") }
}
