import UserNotifications
import Observation

/// 冷启动先收下操作，等资料打开、用户退出正在编辑的页面后再处理。
@MainActor @Observable
final class TodoNotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TodoNotificationRouter()
    nonisolated static let category = "thought.todo.actions"
    nonisolated static let complete = "thought.complete"
    nonisolated static let tenMinutes = "thought.ten"
    nonisolated static let tomorrow = "thought.tomorrow"

    struct Response: Identifiable, Sendable {
        let id = UUID()
        let action: String
        let notice: TodoNotice
    }

    var queue: [Response] = []

    func register() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let actions = [(Self.complete, "完成"), (Self.tenMinutes, "10 分钟后"), (Self.tomorrow, "明天提醒")]
            .map { UNNotificationAction(identifier: $0.0, title: $0.1, options: [.foreground, .authenticationRequired]) }
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: actions,
                                                                 intentIdentifiers: [], options: [])])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let notice = PhoneReminderCenter.decode(response.notification.request.content),
              response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        let entry = Response(action: response.actionIdentifier, notice: notice)
        await enqueue(entry)
    }

    private func enqueue(_ response: Response) { queue.append(response) }
}

/// 通知默认隐藏正文。延期只保存在系统通知中，不写入同步记录。
@MainActor
struct PhoneReminderCenter: TodoReminderCenter {
    static let previewKey = "showTodoNotificationText"
    private let center = UNUserNotificationCenter.current()
    private let prefix = "thought.todo."
    private let snooze = "thought.later."
    private let refill = "thought.refill"
    private var showText: Bool { UserDefaults.standard.bool(forKey: Self.previewKey) }

    func allowed(request: Bool) async throws -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined where request:
            return try await center.requestAuthorization(options: [.alert, .sound])
        default: return false
        }
    }

    nonisolated static func decode(_ content: UNNotificationContent) -> TodoNotice? {
        let info = content.userInfo
        guard let id = (info["id"] as? String).flatMap(UUID.init(uuidString:)),
              let item = (info["item"] as? String).flatMap(UUID.init(uuidString:)),
              let source = info["source"] as? Double, let time = info["time"] as? Double else { return nil }
        return TodoNotice(id: id, itemID: item, occurrence: Date(timeIntervalSince1970: source),
                          time: Date(timeIntervalSince1970: time))
    }

    func pending(for todos: [IdeaRecord]) async throws -> [UUID: Date] {
        let records = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var dates: [UUID: Date] = [:]
        let requests = await center.pendingNotificationRequests()
        try Task.checkCancellation()
        if !showText {
            let exposed = await center.deliveredNotifications().filter {
                $0.request.content.categoryIdentifier == TodoNotificationRouter.category &&
                $0.request.content.userInfo["preview"] as? Bool == true
            }
            if !exposed.isEmpty { center.removeDeliveredNotifications(withIdentifiers: exposed.map { $0.request.identifier }) }
        }
        for request in requests {
            try Task.checkCancellation()
            let key = request.identifier
            guard key.hasPrefix(prefix) || key.hasPrefix(snooze) else { continue }
            guard let notice = Self.decode(request.content), let item = records[notice.itemID], notice.matches(item) else {
                center.removePendingNotificationRequests(withIdentifiers: [key])
                continue
            }
            let same = request.content.body == notice.body(for: item, showText: showText)
            if !same && !showText { center.removePendingNotificationRequests(withIdentifiers: [key]) }
            if key.hasPrefix(snooze) {
                if !same { try await add(notice, item: item, key: key) }
            } else {
                dates[notice.id] = same ? notice.time : .distantPast
            }
        }
        return dates
    }

    func cancel(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids.map { prefix + $0.uuidString })
    }

    func schedule(_ notice: TodoNotice, item: IdeaRecord) async throws {
        try await add(notice, item: item, key: prefix + notice.id.uuidString)
    }

    func remindAgain(_ notice: TodoNotice, item: IdeaRecord, tomorrow: Bool) async throws {
        guard try await allowed(request: false) else { throw BoardRepositoryError.notificationsOff }
        var later = notice
        if tomorrow {
            guard let day = TodoPlan.calendar.date(byAdding: .day, value: 1, to: Date()),
                  let time = TodoPlan.moving(notice.occurrence, to: day) else { throw BoardRepositoryError.invalidIdeaState }
            later.time = time
        } else { later.time = Date.now.addingTimeInterval(600) }
        // 每日循环已在明天同一时间提醒，不再叠一条。
        if item.scheduled(on: later.time), !item.marked(on: later.time),
           TodoPlan.moving(notice.occurrence, to: later.time) == later.time {
            center.removePendingNotificationRequests(withIdentifiers: [snooze + notice.id.uuidString])
            return
        }
        try await add(later, item: item, key: snooze + notice.id.uuidString)
    }

    private func add(_ notice: TodoNotice, item: IdeaRecord, key: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = "小念头"
        content.body = notice.body(for: item, showText: showText)
        content.sound = .default
        content.categoryIdentifier = TodoNotificationRouter.category
        content.userInfo = ["id": notice.id.uuidString, "item": item.id.uuidString,
                            "source": notice.occurrence.timeIntervalSince1970,
                            "time": notice.time.timeIntervalSince1970, "preview": showText]
        let parts = TodoPlan.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: notice.time)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try await center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
    }

    /// 提醒名额有限，远期还有未排入的任务时在最后一批用尽前提示打开应用。
    func updateCoverage(until date: Date?) async throws {
        guard let date else {
            center.removePendingNotificationRequests(withIdentifiers: [refill])
            return
        }
        let pending = await center.pendingNotificationRequests()
        try Task.checkCancellation()
        if pending.contains(where: { $0.identifier == refill && $0.content.userInfo["end"] as? Double == date.timeIntervalSince1970 }) { return }
        let content = UNMutableNotificationContent()
        content.title = "小念头"
        content.body = "请打开小念头，继续安排后面的待办提醒。"
        content.userInfo = ["end": date.timeIntervalSince1970]
        let delay = max(1, date.timeIntervalSinceNow - min(86400, date.timeIntervalSinceNow / 4))
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try await center.add(UNNotificationRequest(identifier: refill, content: content, trigger: trigger))
    }
}
