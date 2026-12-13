import Foundation
import CryptoKit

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
    /// 在后台计算最近的提醒。为普通待办保留已有名额，固定待办按日期滚动补齐。
    nonisolated private static func plan(_ todos: [IdeaRecord], now: Date) async throws -> [(UUID, Date)] {
        let cal = TodoPlan.calendar
        let active = todos.filter { $0.entryKind == .todo && !$0.completed && $0.deletedAt == nil }
        let ordinary = active.compactMap { item -> (UUID, Date)? in
            guard item.fixed == nil, let date = item.reminderAt, date > now else { return nil }
            return (item.id, date)
        }
        let capacity = max(0, 60 - ordinary.count)
        guard capacity > 0 else { return ordinary }
        var rolling: [(UUID, Date)] = []
        for item in active {
            guard let rule = item.fixed, rule.enabled, let start = TodoPlan.date(item.plannedDate) else { continue }
            // 循环待办沿用普通待办的时间，改期或关闭提醒沿用同一套合并规则。
            let clock = item.reminderAt.map { cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) }
            guard let minute = item.isRoutine ? rule.minute : clock else { continue }
            var cursor = now
            var count = 0
            while count < capacity, let day = rule.pattern.next(from: cursor, start: start, calendar: cal),
                  let next = cal.date(byAdding: .day, value: 1, to: day), next > cursor {
                try Task.checkCancellation()
                cursor = next
                guard let date = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
                      date > now, date < next, !item.marked(on: day) else { continue }
                let hash = SHA256.hash(data: Data((item.id.uuidString + TodoPlan.key(day)).utf8))
                let id = hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
                rolling.append((id, date))
                count += 1
            }
            rolling = Array(rolling.sorted {
                $0.1 == $1.1 ? $0.0.uuidString < $1.0.uuidString : $0.1 < $1.1
            }.prefix(capacity))
        }
        return ordinary + rolling
    }

    /// 对比系统现有通知。改期使用同一标识覆盖；只清除本应用管理的待办提醒。
    static func refresh(_ todos: [IdeaRecord], center: TodoReminderCenter, now: Date = Date()) async throws {
        let desired = try await plan(todos, now: now)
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
