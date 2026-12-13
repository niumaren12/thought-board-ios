import Foundation

/// 整理页只统计未归类的有效念头。「今天」按本地日历，「放了很久」严格超过七天。
struct OrganizationList {
    static let oldAge: TimeInterval = 7 * 24 * 60 * 60
    enum Filter: String, CaseIterable {
        case all = "全部"
        case today = "今天"
        case old = "放了很久"
    }

    let all: [IdeaRecord]
    let today: [IdeaRecord]
    let old: [IdeaRecord]

    init(ideas: [IdeaRecord], now: Date, calendar: Calendar = .current) {
        all = ideas.filter { $0.entryKind == .idea && $0.projectID == nil && $0.deletedAt == nil }
        today = all.filter { calendar.isDate($0.createdAt, inSameDayAs: now) }
        old = all.filter { now.timeIntervalSince($0.createdAt) > Self.oldAge }
    }

    subscript(_ filter: Filter) -> [IdeaRecord] {
        switch filter {
        case .all: all
        case .today: today
        case .old: old
        }
    }
}
