import Foundation
import SwiftData

extension BoardRepository {
    static let storeFilename = "Board.store"
    static let appGroupIdentifier = "group.app.local.c53a19.thoughtboard"
    private static let sharedStoreOpenedKey = "thoughtBoard.sharedStoreOpened"

    /// 只有 iPhone 使用 App Group，其他平台继续使用本机资料库。
    static var sharedStoreDirectory: URL? {
        #if os(iOS)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: "ThoughtBoard", directoryHint: .isDirectory)
        #else
        nil
        #endif
    }

    /// 首次打开共享库失败时读取原库。切换成功后，原库只作为备份保留。
    static func makeMigratingContainer(
        legacyDirectory: URL, sharedDirectory: URL?, defaults: UserDefaults
    ) throws -> ModelContainer {
        let legacyStore = legacyDirectory.appending(path: storeFilename)
        let openedSharedStore = defaults.bool(forKey: sharedStoreOpenedKey)
        guard let sharedDirectory else {
            guard !openedSharedStore else { throw BoardRepositoryError.storeUnavailable }
            return try makeContainer(storeURL: legacyStore)
        }

        let sharedStore = sharedDirectory.appending(path: storeFilename)
        let files = FileManager.default
        let sharedStoreExists = files.fileExists(atPath: sharedStore.path)
        if openedSharedStore && !sharedStoreExists { throw BoardRepositoryError.storeUnavailable }

        do {
            let container: ModelContainer
            if !sharedStoreExists, files.fileExists(atPath: legacyStore.path) {
                container = try makeContainerByCopying(from: legacyDirectory, to: sharedDirectory)
            } else {
                container = try makeReadableContainer(at: sharedStore)
            }
            defaults.set(true, forKey: sharedStoreOpenedKey)
            return container
        } catch {
            guard !openedSharedStore else { throw BoardRepositoryError.storeUnavailable }
            return try makeContainer(storeURL: legacyStore)
        }
    }

    /// 先在同卷临时目录复制并校验，再原子移入正式位置。旧库从未打开或修改。
    private static func makeContainerByCopying(from legacy: URL, to shared: URL) throws -> ModelContainer {
        let files = FileManager.default
        let staging = shared.deletingLastPathComponent()
            .appending(path: ".thoughtboard-migration-" + UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: true, attributes: storeDirectoryAttributes)
        defer { try? files.removeItem(at: staging) }

        for suffix in ["", "-wal", "-shm"] {
            let name = storeFilename + suffix
            let origin = legacy.appending(path: name)
            if suffix.isEmpty || files.fileExists(atPath: origin.path) {
                try files.copyItem(at: origin, to: staging.appending(path: name))
            }
        }
        try autoreleasepool {
            _ = try makeReadableContainer(at: staging.appending(path: storeFilename))
        }

        // 同卷 rename 可以替换空目录，遇到已含文件的正式目录会拒绝覆盖。
        let installed = staging.withUnsafeFileSystemRepresentation { origin -> Bool in
            guard let origin else { return false }
            return shared.withUnsafeFileSystemRepresentation { destination in
                guard let destination else { return false }
                return rename(origin, destination) == 0
            }
        }
        guard installed else { throw BoardRepositoryError.storeUnavailable }

        do {
            return try makeReadableContainer(at: shared.appending(path: storeFilename))
        } catch {
            // 正式路径意外打不开时撤回本次副本，原库仍可使用。
            try? files.moveItem(at: shared, to: staging)
            throw error
        }
    }

    /// 成功切换前确认念头、项目和同步日志的表均可读取。
    private static func makeReadableContainer(at url: URL) throws -> ModelContainer {
        let container = try makeContainer(storeURL: url)
        let context = ModelContext(container)
        _ = try context.fetchCount(FetchDescriptor<StoredIdea>())
        _ = try context.fetchCount(FetchDescriptor<StoredProject>())
        _ = try context.fetchCount(FetchDescriptor<StoredBoardSync>())
        return container
    }
}
