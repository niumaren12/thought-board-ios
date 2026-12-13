import Foundation

/// 周一到周日使用 1...7。月末不足指定天数时在该月最后一天安排。
enum FixedFrequency: String, CaseIterable, Codable, Sendable {
    case daily = "每天", weekdays = "工作日", weekly = "每周", monthly = "每月", interval = "自定义间隔"
}

struct FixedPattern: Equatable, Codable, Sendable {
    var frequency: FixedFrequency = .daily
    var weekdays: Set<Int> = [1]
    var monthDay = 1
    var interval = 2

    var valid: Bool {
        (1...31).contains(monthDay) && (1...365).contains(interval) &&
        weekdays.isSubset(of: Set(1...7)) && (frequency != .weekly || !weekdays.isEmpty)
    }

    static let names = ["一","二","三","四","五","六","日"]

    var label: String {
        switch frequency {
        case .daily, .weekdays: frequency.rawValue
        case .weekly: "每周" + weekdays.sorted().filter { (1...7).contains($0) }.map { Self.names[$0-1] }.joined(separator: "、")
        case .monthly: "每月 \(monthDay) 日"
        case .interval: "每 \(interval) 天"
        }
    }

    /// 直接跳到下一个匹配日，避免间隔较长时从开始日逐日扫描。
    func next(from date: Date, start: Date, calendar cal: Calendar) -> Date? {
        guard valid else { return nil }
        let first = cal.startOfDay(for: start)
        let day = max(cal.startOfDay(for: date), first)
        switch frequency {
        case .daily: return day
        case .weekdays, .weekly:
            let weekday = (cal.component(.weekday, from: day) + 5) % 7
            let list = frequency == .weekdays ? Set(1...5) : weekdays
            guard let offset = (0..<7).first(where: { list.contains((weekday + $0) % 7 + 1) }) else { return nil }
            return cal.date(byAdding: .day, value: offset, to: day)
        case .monthly:
            guard let beginning = cal.dateInterval(of: .month, for: day)?.start else { return nil }
            for offset in 0...1 {
                guard let month = cal.date(byAdding: .month, value: offset, to: beginning),
                      let days = cal.range(of: .day, in: .month, for: month)?.count,
                      let result = cal.date(byAdding: .day, value: min(days, monthDay) - 1, to: month) else { return nil }
                if result >= day { return result }
            }
            return nil
        case .interval:
            guard let elapsed = cal.dateComponents([.day], from: first, to: day).day else { return nil }
            return cal.date(byAdding: .day, value: (interval - elapsed % interval) % interval, to: day)
        }
    }
}

/// 完成时冻结当时的文字与时段。撤销也留下修改时间，供离线合并判断。
struct FixedMark: Equatable, Codable, Sendable {
    var done: Bool
    var text: String
    var slot: DaySlot
    var changed: Date
}

/// 每个固定待办只存一条，沿用待办的计划日作为起点。提醒为本地零点起的分钟数。
struct FixedSchedule: Equatable, Codable, Sendable {
    var pattern = FixedPattern()
    var enabled = true
    var minute: Int?
    /// 旧固定待办留空，逐日勾选。开启后仅用间隔计算日期，完成状态和提醒沿用原待办字段。
    var untilDone: Bool?
    var marks: [String: FixedMark] = [:]

    var label: String {
        pattern.label + (minute.map { String(format: " · %02d:%02d", $0 / 60, $0 % 60) } ?? "")
    }

    var valid: Bool {
        if untilDone == true {
            return pattern.valid && pattern.frequency == .interval && enabled && minute == nil && marks.isEmpty
        }
        return pattern.valid && (minute.map { (0..<1440).contains($0) } ?? true) &&
            marks.allSatisfy { TodoPlan.date($0.key) != nil && $0.value.changed.timeIntervalSinceReferenceDate.isFinite }
    }

    /// 不同日期的操作相互独立；同日离线操作取较新的一次。
    mutating func mergeMarks(_ other: FixedSchedule) {
        marks.merge(other.marks) { a, b in
            if a.changed != b.changed { return a.changed > b.changed ? a : b }
            if a.done != b.done { return a.done ? a : b }
            return (a.text, a.slot.rawValue) > (b.text, b.slot.rawValue) ? a : b
        }
    }
}

extension IdeaRecord {
    /// 普通待办可选择按间隔再次出现，仍可保留所属项目和原标识。
    var repeatDays: Int? { fixed?.untilDone == true ? fixed?.pattern.interval : nil }
    var isRoutine: Bool { fixed != nil && repeatDays == nil }

    var validFixed: Bool {
        guard let fixed else { return true }
        return entryKind == .todo && TodoPlan.date(plannedDate) != nil && fixed.valid &&
            (fixed.untilDone == true || (projectID == nil && reminderAt == nil))
    }

    func scheduled(on date: Date) -> Bool {
        guard deletedAt == nil, !completed, let fixed, fixed.enabled, let start = TodoPlan.date(plannedDate) else { return false }
        let cal = TodoPlan.calendar
        return fixed.pattern.next(from: date, start: start, calendar: cal) == cal.startOfDay(for: date)
    }

    func marked(on date: Date) -> Bool {
        guard isRoutine, let fixed else { return completed }
        return fixed.marks[TodoPlan.key(date)]?.done == true
    }
}

extension BoardRepository {
    var fixedTodos: [IdeaRecord] {
        let all = todos.filter(\.isRoutine)
        return all.filter { $0.fixed?.enabled == true } + all.filter { $0.fixed?.enabled == false }
    }

    /// 普通待办按日期一次计数。仅对循环规则展开可见的几天，跳过历史、已完成和停用的日期。
    func pendingTodoCounts(on dates: [Date], today: Date) -> [String: Int] {
        let start = TodoPlan.key(today)
        let visible = Dictionary(dates.map { (TodoPlan.key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var counts = [String: Int]()
        for item in todos where !item.completed {
            if item.fixed == nil {
                if let key = item.plannedDate, visible[key] != nil { counts[key, default: 0] += 1 }
            } else {
                for (key, date) in visible where key >= start && item.scheduled(on: date) && !item.marked(on: date) {
                    counts[key, default: 0] += 1
                }
            }
        }
        return counts
    }

    /// 已完成的日期可独立回看。暂停、编辑和软删除都不抹掉这些历史。
    func todos(on date: Date, today: Date) -> [IdeaRecord] {
        let key = TodoPlan.key(date)
        let currentOrFuture = key >= TodoPlan.key(today)
        let ordinary = todos.filter { item in
            if item.isRoutine { return false }
            guard item.repeatDays != nil else { return item.plannedDate == key }
            if item.completed { return (item.doneAt.map(TodoPlan.key) ?? item.plannedDate) == key }
            return currentOrFuture && item.scheduled(on: date)
        }
        return ordinary + ideas.filter {
            $0.isRoutine && ($0.marked(on: date) || (currentOrFuture && $0.scheduled(on: date)))
        }
    }
}
