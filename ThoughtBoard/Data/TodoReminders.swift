import Foundation
import CryptoKit

/// 通知只引用原任务和原定时间。稍后再提醒不改变任务本身及其循环规则。
struct TodoNotice: Equatable, Sendable {
    let id: UUID
    let itemID: UUID
    let occurrence: Date
    var time: Date

    init(id: UUID, itemID: UUID, occurrence: Date, time: Date? = nil) {
        self.id = id
        self.itemID = itemID
        self.occurrence = occurrence
        self.time = time ?? occurrence
    }

    func matches(_ item: IdeaRecord) -> Bool {
        guard item.id == itemID, item.deletedAt == nil, item.entryKind == .todo,
              !item.marked(on: occurrence) else { return false }
        if item.fixed == nil { return item.reminderAt == occurrence }
        guard item.scheduled(on: occurrence) else { return false }
        let cal = TodoPlan.calendar
        let minute = cal.component(.hour, from: occurrence) * 60 + cal.component(.minute, from: occurrence)
        if item.isRoutine { return item.fixed?.minute == minute }
        return item.reminderAt.flatMap { TodoPlan.moving($0, to: occurrence) } == occurrence
    }

    func body(for item: IdeaRecord, showText: Bool) -> String {
        showText ? String(item.text.prefix(100)) : "有一条待办需要你看看。"
    }
}

/// 只有明确点击提醒才会申请权限。常规核对只查询，不弹系统提示。
@MainActor
protocol TodoReminderCenter {
    func allowed(request: Bool) async throws -> Bool
    func pending(for todos: [IdeaRecord]) async throws -> [UUID: Date]
    func cancel(_ ids: Set<UUID>)
    func schedule(_ notice: TodoNotice, item: IdeaRecord) async throws
    func updateCoverage(until date: Date?) async throws
}

@MainActor
enum TodoReminders {
    /// 在后台计算最近的提醒。普通和固定待办共同按时间取最近 60 条，多算一条判断是否需要补排。
    nonisolated private static func plan(_ todos: [IdeaRecord], now: Date) async throws -> [TodoNotice] {
        let cal = TodoPlan.calendar
        let active = todos.filter { $0.entryKind == .todo && !$0.completed && $0.deletedAt == nil }
        let ordinary = active.compactMap { item -> TodoNotice? in
            guard item.fixed == nil, let date = item.reminderAt, date > now else { return nil }
            return TodoNotice(id: item.id, itemID: item.id, occurrence: date)
        }
        let capacity = 61
        var rolling = Array(ordinary.sorted(by: earlier).prefix(capacity))
        for item in active {
            guard let rule = item.fixed, rule.enabled, let start = TodoPlan.date(item.plannedDate) else { continue }
            // 循环待办沿用普通待办的时间，改期或关闭提醒沿用同一套合并规则。
            let clock = item.reminderAt.map { cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) }
            guard let minute = item.isRoutine ? rule.minute : clock else { continue }
            let cutoff = rolling.count == capacity ? rolling.last?.time : nil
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
                if let cutoff, date > cutoff { break }
                rolling.append(TodoNotice(id: id, itemID: item.id, occurrence: date))
                count += 1
            }
            rolling = Array(rolling.sorted(by: earlier).prefix(capacity))
        }
        return rolling
    }

    nonisolated private static func earlier(_ a: TodoNotice, _ b: TodoNotice) -> Bool {
        a.time == b.time ? a.id.uuidString < b.id.uuidString : a.time < b.time
    }

    /// 对比系统现有通知。改期使用同一标识覆盖；只清除本应用管理的待办提醒。
    static func refresh(_ todos: [IdeaRecord], center: TodoReminderCenter, now: Date = Date()) async throws {
        let planned = try await plan(todos, now: now)
        let desired = planned.prefix(60)
        let records = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pending = try await center.pending(for: todos)
        try Task.checkCancellation()
        center.cancel(Set(pending.keys).subtracting(desired.map(\.id)))
        guard !desired.isEmpty else { return try await center.updateCoverage(until: nil) }
        guard try await center.allowed(request: false) else { throw BoardRepositoryError.notificationsOff }
        for notice in desired where pending[notice.id] != notice.time {
            try Task.checkCancellation()
            if let item = records[notice.itemID] { try await center.schedule(notice, item: item) }
        }
        try Task.checkCancellation()
        try await center.updateCoverage(until: planned.count > desired.count ? desired.last?.time : nil)
    }
}
