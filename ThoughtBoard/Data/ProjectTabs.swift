import Foundation

/// 按首次看到的顺序固定。项目归档后保留位置，恢复时回到原处。
enum ProjectTabs {
    static func reconcile(_ stored: [UUID], with active: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return (stored + active).filter { seen.insert($0).inserted }
    }

    static func sorted(_ projects: [ProjectRecord], order: [UUID]) -> [ProjectRecord] {
        let items = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let normal = reconcile(order, with: projects.map(\.id)).compactMap { items[$0] }.filter { $0.pinnedAt == nil }
        return projects.filter { $0.pinnedAt != nil } + normal
    }

    static func move(_ id: UUID, to target: UUID, in order: [UUID]) -> [UUID] {
        guard let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { return order }
        var moved = order
        moved.remove(at: from)
        moved.insert(id, at: to)
        return moved
    }
}
