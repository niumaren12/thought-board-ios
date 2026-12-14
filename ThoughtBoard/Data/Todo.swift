import Foundation

enum EntryKind: String, Codable, Sendable { case idea, todo, memo }

enum DaySlot: String, CaseIterable, Codable, Sendable {
    case anytime, morning, afternoon, evening

    var label: String {
        switch self {
        case .anytime: "随时"
        case .morning: "上午"
        case .afternoon: "下午"
        case .evening: "晚上"
        }
    }

    /// 只有用户打开提醒时才使用时段预设。
    var reminderHour: Int? {
        switch self {
        case .anytime: nil
        case .morning: 9
        case .afternoon: 14
        case .evening: 19
        }
    }
}

extension IdeaRecord {
    var entryKind: EntryKind { kind ?? .idea }
    var listTitle: String {
        if entryKind == .memo { return "备忘录 · " + memoTitle }
        if isRoutine, let fixed { return (fixed.enabled ? "固定待办 · " : "已暂停 · ") + text + " · " + fixed.label }
        if entryKind == .todo { return (completed ? "已完成 · " : "待办 · ") + text }
        return text
    }

    var completed: Bool { isDone == true }

    /// 同步冲突另存时也必须保留待办信息。
    mutating func copyDetails(from other: IdeaRecord) {
        fixed = other.fixed
        waitingIn = other.waitingIn
        title = other.title
        mergedCount = other.mergedCount
        kind = other.kind
        isDone = other.isDone
        doneAt = other.doneAt
        plannedDate = other.plannedDate
        timeSlot = other.timeSlot
        reminderAt = other.reminderAt
        kindChangedAt = other.kindChangedAt
        doneChangedAt = other.doneChangedAt
        dayChangedAt = other.dayChangedAt
        slotChangedAt = other.slotChangedAt
        reminderChangedAt = other.reminderChangedAt
    }
}

/// 计划日按当地公历保存，跨时区后仍显示原来的日期。
struct TodoPlan: Equatable {
    var day: Date
    var slot: DaySlot
    var reminder: Date?
    var repeatDays: Int?

    static func intervalLabel(_ days: Int) -> String {
        switch days {
        case 1: "每天"
        case 7: "每周"
        case 14: "每两周"
        default: "每 \(days) 天"
        }
    }

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current
        return value
    }

    static func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ key: String?) -> Date? {
        guard let key else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Self.key(date) == key else { return nil }
        return date
    }

    /// 改期时保留本地提醒时间。
    /// 按当地日历顺延，跨夏令时也保留原来的提醒钟点。未设提醒的待办不会被打开提醒。
    enum Shortcut { case later, tomorrow, dayAfter, monday }

    static func postponed(_ item: IdeaRecord, by shortcut: Shortcut, now: Date = .now) throws -> Self {
        guard item.entryKind == .todo, !item.isRoutine, !item.completed, item.deletedAt == nil else {
            throw BoardRepositoryError.invalidIdeaState
        }
        let offset: Int
        switch shortcut {
        case .later:
            let later = now.addingTimeInterval(3600)
            guard calendar.isDate(later, inSameDayAs: now) else { throw BoardRepositoryError.invalidIdeaState }
            let hour = calendar.component(.hour, from: later)
            return Self(day: later, slot: hour < 12 ? .morning : hour < 18 ? .afternoon : .evening,
                        reminder: item.reminderAt == nil ? nil : later, repeatDays: item.repeatDays)
        case .tomorrow: offset = 1
        case .dayAfter: offset = 2
        case .monday: offset = 7 - (calendar.component(.weekday, from: now) + 5) % 7
        }
        guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else {
            throw BoardRepositoryError.invalidIdeaState
        }
        let reminder = item.reminderAt.flatMap { moving($0, to: day) }
        guard item.reminderAt == nil || reminder.map({ key($0) == key(day) }) == true else {
            throw BoardRepositoryError.invalidIdeaState
        }
        return Self(day: day, slot: item.timeSlot ?? .anytime, reminder: reminder, repeatDays: item.repeatDays)
    }

    static func moving(_ time: Date, to day: Date) -> Date? {
        calendar.date(bySettingHour: calendar.component(.hour, from: time),
                      minute: calendar.component(.minute, from: time), second: 0, of: day)
    }
}

struct TodoUndo {
    let before: [IdeaRecord]
    let after: [IdeaRecord]
    let inserted: Bool
}

extension IdeaRecord {
    /// 时间相等时也按固定值裁决，互换设备角色仍得到相同结果。
    mutating func mergeDetails(base: IdeaRecord, incoming b: IdeaRecord, current c: IdeaRecord) {
        func select<T: Equatable>(_ field: KeyPath<IdeaRecord, T>, _ stamp: KeyPath<IdeaRecord, Date?>,
                                  _ key: (IdeaRecord) -> String) -> IdeaRecord {
            let left = b[keyPath: stamp], right = c[keyPath: stamp]
            if b[keyPath: field] == base[keyPath: field] && left == base[keyPath: stamp] { return c }
            if c[keyPath: field] == base[keyPath: field] && right == base[keyPath: stamp] { return b }
            if left == right { return key(b) > key(c) ? b : c }
            return (left ?? .distantPast) > (right ?? .distantPast) ? b : c
        }
        let type = select(\.kind, \.kindChangedAt) { $0.entryKind.rawValue }
        kind = type.kind
        kindChangedAt = type.kindChangedAt
        guard entryKind == .todo else { return }
        let completion = select(\.isDone, \.doneChangedAt) {
            $0.completed ? "1-\($0.doneAt?.timeIntervalSince1970 ?? 0)" : "0"
        }
        isDone = completion.isDone
        doneAt = completion.doneAt
        doneChangedAt = completion.doneChangedAt
        let day = select(\.plannedDate, \.dayChangedAt) { $0.plannedDate ?? "" }
        plannedDate = day.plannedDate
        dayChangedAt = day.dayChangedAt
        let slot = select(\.timeSlot, \.slotChangedAt) { $0.timeSlot?.rawValue ?? "" }
        timeSlot = slot.timeSlot
        slotChangedAt = slot.slotChangedAt
        let alert = select(\.reminderAt, \.reminderChangedAt) { String($0.reminderAt?.timeIntervalSince1970 ?? 0) }
        reminderAt = alert.reminderAt
        reminderChangedAt = alert.reminderChangedAt
        if let time = reminderAt, alert.plannedDate != plannedDate, let date = TodoPlan.date(plannedDate) {
            reminderAt = TodoPlan.moving(time, to: date)
        }
    }
}
