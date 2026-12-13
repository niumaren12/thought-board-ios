import Foundation

/// 只有明确点击提醒才会申请权限。常规核对只查询，不弹系统提示。
@MainActor
protocol TodoReminderCenter {
    func allowed(request: Bool) async throws -> Bool
    func pending() async -> [UUID: Date]
    func cancel(_ ids: Set<UUID>)
    func schedule(id: UUID, at time: Date) async throws
}

@MainActor
enum TodoReminders {
    /// 对比系统现有通知。改期使用同一标识覆盖；只清除本应用管理的待办提醒。
    static func refresh(_ todos: [IdeaRecord], center: TodoReminderCenter, now: Date = Date()) async throws {
        let desired = todos.filter { $0.entryKind == .todo && !$0.completed && $0.deletedAt == nil }
            .compactMap { item -> (UUID, Date)? in
                guard let date = item.reminderAt, date > now else { return nil }
                return (item.id, date)
            }
        let pending = await center.pending()
        try Task.checkCancellation()
        center.cancel(Set(pending.keys).subtracting(desired.map(\.0)))
        guard !desired.isEmpty else { return }
        guard try await center.allowed(request: false) else { throw BoardRepositoryError.notificationsOff }
        for (id, time) in desired.sorted(by: { $0.1 < $1.1 }) where pending[id] != time {
            try Task.checkCancellation()
            try await center.schedule(id: id, at: time)
        }
    }
}
