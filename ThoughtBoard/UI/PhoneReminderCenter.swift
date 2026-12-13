import UserNotifications

/// 通知内容不包含正文，锁屏上只提示有一条待办。
@MainActor
struct PhoneReminderCenter: TodoReminderCenter {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "thought.todo."

    func allowed(request: Bool) async throws -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined where request:
            return try await center.requestAuthorization(options: [.alert, .sound])
        default: return false
        }
    }

    func pending() async -> [UUID: Date] {
        var dates: [UUID: Date] = [:]
        for item in await center.pendingNotificationRequests() where item.identifier.hasPrefix(prefix) {
            if let id = UUID(uuidString: String(item.identifier.dropFirst(prefix.count))),
               let value = item.content.userInfo["time"] as? Double {
                dates[id] = Date(timeIntervalSince1970: value)
            }
        }
        return dates
    }

    func cancel(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids.map { prefix + $0.uuidString })
    }

    func schedule(id: UUID, at time: Date) async throws {
        let content = UNMutableNotificationContent()
        content.title = "小念头"
        content.body = "有一条待办需要你看看。"
        content.sound = .default
        content.userInfo = ["time": time.timeIntervalSince1970]
        let parts = TodoPlan.calendar.dateComponents(in: .current, from: time)
        var exact = DateComponents()
        exact.calendar = TodoPlan.calendar
        exact.timeZone = .current
        exact.year = parts.year
        exact.month = parts.month
        exact.day = parts.day
        exact.hour = parts.hour
        exact.minute = parts.minute
        exact.second = parts.second
        let trigger = UNCalendarNotificationTrigger(dateMatching: exact, repeats: false)
        try await center.add(UNNotificationRequest(identifier: prefix + id.uuidString, content: content, trigger: trigger))
    }
}
