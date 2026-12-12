import Foundation

/// 每日主题的稳定标识，设置只保存标识，不保存界面颜色。
enum ThemePalette: String, CaseIterable {
    case lavender, mint, peach, sky, lemon, berry

    struct Colors: Equatable {
        let accent: UInt32
        let background: UInt32
        let tints: [UInt32]
    }

    var title: String {
        switch self {
        case .lavender: return "薰衣草"
        case .mint: return "薄荷"
        case .peach: return "蜜桃"
        case .sky: return "天空"
        case .lemon: return "柠檬"
        case .berry: return "莓果"
        }
    }

    var colors: Colors {
        switch self {
        case .lavender: return Colors(accent: 0x6A5AD8, background: 0xFCFBFF, tints: [0xE9E4FB, 0xD5ECE8, 0xFDE9E1])
        case .mint: return Colors(accent: 0x17775F, background: 0xFAFEFC, tints: [0xD5F0E6, 0xFDF1D6, 0xE3EEFD])
        case .peach: return Colors(accent: 0xC2502E, background: 0xFFFBF9, tints: [0xFDE0D6, 0xFFF0CC, 0xE9E4FB])
        case .sky: return Colors(accent: 0x2A6FD0, background: 0xF9FCFF, tints: [0xD9E8FB, 0xE4DEFA, 0xD5ECE8])
        case .lemon: return Colors(accent: 0x8A6D00, background: 0xFFFEF7, tints: [0xFBF0C4, 0xD5F0E6, 0xFDE9E1])
        case .berry: return Colors(accent: 0xB83A7A, background: 0xFFF9FC, tints: [0xFADCEB, 0xE4DEFA, 0xFDF1D6])
        }
    }

    /// 按本地日期稳定取色。今天与昨天最终选中的颜色相同才顺延一套。
    static func palette(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> Self {
        let count = allCases.count
        var day = calendar.startOfDay(for: date)
        var candidate = candidateIndex(for: day, calendar: calendar)
        var candidates = [candidate]

        while let previous = calendar.date(byAdding: .day, value: -1, to: day), previous < day {
            let earlier = candidateIndex(for: previous, calendar: calendar)
            // 昨天无论是否顺延都不会撞色时，可以从当前候选向前计算。
            guard earlier == candidate || (earlier + 1) % count == candidate else { break }
            candidates.append(earlier)
            candidate = earlier
            day = previous
        }

        let index = candidates.reversed().dropFirst().reduce(candidate) { previous, today in
            today == previous ? (today + 1) % count : today
        }
        return allCases[index]
    }

    private static func candidateIndex(for day: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let dateKey = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        // FNV-1a 固定哈希值，不受 Swift 进程的随机哈希种子影响。
        let hash = dateKey.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { hash, byte in
            (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return Int(hash % UInt64(allCases.count))
    }
}
