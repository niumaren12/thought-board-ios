import Foundation

/// 只提供情境短句。错误、警告和权限提示由原有流程直接显示。
enum PhraseBook {
    static let recentLimit = 8

    enum Scene: Hashable {
        case homeGreeting, composerPlaceholder, savedIdea, voiceStart, voicePause
        case todosCleared, noTodosToday, organizingBacklog, organizingDone
        case searchEmpty, memosEmpty, trash

        var plainText: String {
            switch self {
            case .homeGreeting: return "有什么想法，可以记下来。"
            case .composerPlaceholder: return "写下一个念头"
            case .savedIdea: return "已保存"
            case .voiceStart: return "正在听"
            case .voicePause: return "还在听，想好了再说。"
            case .todosCleared: return "今天的待办已完成"
            case .noTodosToday: return "今天没有待办"
            case .organizingBacklog: return "挑几条先处理就好。"
            case .organizingDone: return "整理完成"
            case .searchEmpty: return "没有找到"
            case .memosEmpty: return "还没有备忘录"
            case .trash: return "已删除的内容可以在这里恢复。"
            }
        }
    }

    enum Tone {
        case warm, playful, teasing
    }

    enum Period: Equatable {
        case morning, noon, afternoon, evening, lateNight

        init(hour: Int) {
            switch hour {
            case 5..<11: self = .morning
            case 11..<14: self = .noon
            case 14..<18: self = .afternoon
            case 18..<23: self = .evening
            default: self = .lateNight
            }
        }
    }

    struct Context {
        let period: Period
        let periodDay: Date
        let isWeekend: Bool
        var todayIdeaCount: Int?
        var unfiledCount: Int?
        var completedTodoCount: Int?
        var pendingTodoCount: Int?
        var isEmpty: Bool?
        var hasTodoBacklog = false
        var hasOverdueTodos = false

        init(date: Date, calendar: Calendar = .autoupdatingCurrent) {
            let hour = calendar.component(.hour, from: date)
            period = Period(hour: hour)
            isWeekend = calendar.isDateInWeekend(date)
            let day = calendar.startOfDay(for: date)
            // 23 点到次日 5 点是同一个时段。
            periodDay = hour < 5 ? calendar.date(byAdding: .day, value: -1, to: day) ?? day : day
        }

        var avoidsTeasing: Bool { hasTodoBacklog || hasOverdueTodos }
    }

    struct Selection: Equatable {
        let id: String?
        let text: String
    }

    /// 随机函数接收有效票号范围。传入的最近记录由旧到新排列。
    static func pick(
        scene: Scene, context: Context, recent: [String?], enabled: Bool = true,
        rng: (Range<Int>) -> Int = { Int.random(in: $0) }
    ) -> Selection {
        let fallback = Selection(id: nil, text: scene.plainText)
        guard enabled else { return fallback }

        let excluded = Set(recent.suffix(recentLimit).compactMap { $0 })
        let available = phrases.filter { phrase in
            phrase.scene == scene && !excluded.contains(phrase.id) && phrase.condition.matches(context)
                && (context.period != .lateNight || phrase.tone == .warm)
                && (phrase.tone != .teasing || (!context.avoidsTeasing && scene != .trash && scene != .organizingBacklog))
        }
        let ticketCount = available.reduce(0) { $0 + $1.weight }
        guard ticketCount > 0 else { return fallback }

        var ticket = rng(0..<ticketCount)
        for phrase in available {
            if (0..<phrase.weight).contains(ticket) {
                return Selection(id: phrase.id, text: phrase.text)
            }
            ticket -= phrase.weight
        }
        return fallback
    }

    private struct Condition {
        var period: Period? = nil
        var weekend: Bool? = nil
        var todayIdeas: ClosedRange<Int>? = nil
        var unfiled: ClosedRange<Int>? = nil
        var completedTodos: ClosedRange<Int>? = nil
        var pendingTodos: ClosedRange<Int>? = nil
        var empty: Bool? = nil

        func matches(_ context: Context) -> Bool {
            (period == nil || period == context.period)
                && (weekend == nil || weekend == context.isWeekend)
                && (empty == nil || empty == context.isEmpty)
                && contains(todayIdeas, context.todayIdeaCount)
                && contains(unfiled, context.unfiledCount)
                && contains(completedTodos, context.completedTodoCount)
                && contains(pendingTodos, context.pendingTodoCount)
        }

        private func contains(_ range: ClosedRange<Int>?, _ value: Int?) -> Bool {
            guard let range else { return true }
            return value.map(range.contains) ?? false
        }
    }

    private struct Phrase {
        let id: String
        let scene: Scene
        let tone: Tone
        let text: String
        let condition: Condition
        let weight: Int

        init(_ id: String, _ scene: Scene, _ tone: Tone, _ text: String,
             condition: Condition = Condition(), weight: Int = 1) {
            self.id = id
            self.scene = scene
            self.tone = tone
            self.text = text
            self.condition = condition
            self.weight = weight
        }
    }

    private static let phrases = [
        Phrase("home.afternoon.warm", .homeGreeting, .warm, "下午好，想到什么，我帮你收着。", condition: .init(period: .afternoon)),
        Phrase("home.afternoon.playful", .homeGreeting, .playful, "下午好，走神时冒出来的点子最值钱。", condition: .init(period: .afternoon)),
        Phrase("home.afternoon.teasing", .homeGreeting, .teasing, "下午的你，是不是又在走神？先记下来。", condition: .init(period: .afternoon)),
        Phrase("home.morning.warm", .homeGreeting, .warm, "早上好，想到什么先放这儿。", condition: .init(period: .morning)),
        Phrase("home.morning.playful", .homeGreeting, .playful, "早上好，脑子刚开机，慢慢来。", condition: .init(period: .morning)),
        Phrase("home.morning.teasing", .homeGreeting, .teasing, "这么早就有念头了？佩服。", condition: .init(period: .morning)),
        Phrase("home.morning.weekend", .homeGreeting, .warm, "周末早上好，想到什么就记下来。", condition: .init(period: .morning, weekend: true)),
        Phrase("home.night.warm", .homeGreeting, .warm, "这么晚了，先记下来，明天再想。", condition: .init(period: .lateNight)),
        Phrase("composer.warm", .composerPlaceholder, .warm, "想到什么，先放进来。", weight: 2),
        Phrase("composer.playful", .composerPlaceholder, .playful, "想到什么，先丢进来…"),
        Phrase("composer.teasing", .composerPlaceholder, .teasing, "又想到什么了？说吧。"),
        Phrase("saved.warm", .savedIdea, .warm, "记好了，放心交给我。"),
        Phrase("saved.playful", .savedIdea, .playful, "记下啦，脑子又空出一块。"),
        Phrase("saved.teasing", .savedIdea, .teasing, "又一个念头入库，今天挺勤快。", condition: .init(todayIdeas: 2...Int.max)),
        Phrase("voice.start.warm", .voiceStart, .warm, "慢慢说，我在听。"),
        Phrase("voice.start.playful", .voiceStart, .playful, "不着急，想好了再说。"),
        Phrase("voice.start.teasing", .voiceStart, .teasing, "想说什么就说，我在听。"),
        Phrase("voice.pause.warm", .voicePause, .warm, "慢慢来，我在听。"),
        Phrase("voice.pause.playful", .voicePause, .playful, "卡壳了？喘口气，接着说。"),
        Phrase("voice.pause.teasing", .voicePause, .teasing, "词穷了？说一半的也算数。"),
        Phrase("todo.cleared.warm", .todosCleared, .warm, "今天的事都做完了，辛苦啦。"),
        Phrase("todo.cleared.playful", .todosCleared, .playful, "待办清空，剩下的时间归你。"),
        Phrase("todo.cleared.teasing", .todosCleared, .teasing, "居然全做完了，今天有点厉害。", condition: .init(completedTodos: 1...Int.max, pendingTodos: 0...0)),
        Phrase("todo.empty.warm", .noTodosToday, .warm, "今天没有安排，好好歇着也是正事。"),
        Phrase("todo.empty.playful", .noTodosToday, .playful, "今天空空如也，先做一件小事就好。"),
        Phrase("todo.empty.teasing", .noTodosToday, .teasing, "一件事都没排？这是打算躺平啊。"),
        Phrase("organize.backlog.warm", .organizingBacklog, .warm, "慢慢来，先挑几条处理就好。"),
        Phrase("organize.backlog.eight", .organizingBacklog, .playful, "有 8 条，先挑几条处理就好。", condition: .init(unfiled: 8...8)),
        Phrase("organize.done.warm", .organizingDone, .warm, "整理好了，心里是不是清爽一点？"),
        Phrase("organize.done.playful", .organizingDone, .playful, "收件箱清空，干净利落。", condition: .init(empty: true)),
        Phrase("organize.done.teasing", .organizingDone, .teasing, "终于清完了，它们等你好久了。", condition: .init(empty: true)),
        Phrase("search.empty.warm", .searchEmpty, .warm, "没找到，换个说法试试看？"),
        Phrase("search.empty.playful", .searchEmpty, .playful, "翻遍了也没找到，换个词试试？"),
        Phrase("search.empty.teasing", .searchEmpty, .teasing, "你确定是记在这里了吗？"),
        Phrase("memo.empty.warm", .memosEmpty, .warm, "长一点的想法，可以在这里安家。"),
        Phrase("memo.empty.playful", .memosEmpty, .playful, "长一点的想法，在这里安家。"),
        Phrase("memo.empty.teasing", .memosEmpty, .teasing, "还没有备忘录？你的想法都挺短嘛。"),
        Phrase("trash.warm", .trash, .warm, "放手也是整理的一部分。"),
        Phrase("trash.playful", .trash, .playful, "放手也是整理的一部分，后悔了还能找回来。")
    ]
}

/// 按显示时机更新短句。同一场景重绘始终复用已经显示的文字。
struct PhrasePresentation {
    private struct DisplayKey: Equatable {
        let period: PhraseBook.Period
        let day: Date
        let avoidsTeasing: Bool
        let enabled: Bool
    }

    private var displayed: [PhraseBook.Scene: (key: DisplayKey, choice: PhraseBook.Selection)] = [:]
    private var recent: [String?] = []

    mutating func text(
        scene: PhraseBook.Scene, context: PhraseBook.Context, enabled: Bool, stateChanged: Bool = false,
        rng: (Range<Int>) -> Int = { Int.random(in: $0) }
    ) -> String {
        let key = DisplayKey(period: context.period, day: context.periodDay,
                             avoidsTeasing: context.avoidsTeasing, enabled: enabled)
        if let previous = displayed[scene], previous.key == key, !stateChanged {
            return previous.choice.text
        }

        let choice = PhraseBook.pick(scene: scene, context: context, recent: recent, enabled: enabled, rng: rng)
        displayed[scene] = (key, choice)
        recent.append(choice.id)
        if recent.count > PhraseBook.recentLimit {
            recent.removeFirst()
        }
        return choice.text
    }
}
