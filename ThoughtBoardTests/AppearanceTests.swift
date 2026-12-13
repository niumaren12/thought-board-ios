import Foundation
import XCTest
@testable import ThoughtBoard

final class AppearanceTests: XCTestCase {
    func testProjectPaletteChangesVisibleChoicesWithoutRecoloringExistingProjects() {
        var palette = ProjectPalette()
        let all = Set(ProjectPalette.swatches.map { $0.token })
        XCTAssertEqual(all.count, 18)
        var last = Set<String>()
        for _ in 0..<12 {
            let row = palette.next(current: nil)
            XCTAssertEqual(Set(row), all)
            XCTAssertEqual(row.count, 18)
            XCTAssertNotEqual(Set(row.prefix(6)), last)
            last = Set(row.prefix(6))
        }
        for token in ["sand", "sage", "lilac", "legacy"] {
            let row = palette.next(current: token)
            XCTAssertEqual(row.first, token)
            XCTAssertEqual(row.count, Set(row).count)
            XCTAssertTrue(all.isSubset(of: row))
        }
    }

    /// 使用明确的本地时区，避免受测试机设置变化影响。
    private func calendar(in identifier: String = "Asia/Shanghai") throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
        return calendar
    }

    private func date(_ day: Int, hour: Int, in calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }

    func testPaletteRepeatsOnSameLocalDayAndSwitchesAtMidnight() throws {
        let shanghai = try calendar()
        let losAngeles = try calendar(in: "America/Los_Angeles")
        let daytime = try date(12, hour: 18, in: shanghai)
        let lastHour = try date(12, hour: 23, in: shanghai)
        let midnight = try date(13, hour: 0, in: shanghai)
        let before = ThemePalette.palette(for: daytime, calendar: shanghai)
        XCTAssertEqual(ThemePalette.palette(for: lastHour, calendar: shanghai), before)
        XCTAssertNotEqual(ThemePalette.palette(for: midnight, calendar: shanghai), before)
        XCTAssertEqual(
            ThemePalette.palette(for: lastHour, calendar: losAngeles),
            ThemePalette.palette(for: midnight, calendar: losAngeles)
        )
    }

    func testAllSixPalettesAppearWithoutAdjacentRepeatsIncludingDST() throws {
        let calendar = try calendar(in: "America/Los_Angeles")
        let start = try date(1, hour: 0, in: calendar)
        var previous: ThemePalette?
        var seen = Set<ThemePalette>()
        for offset in 0..<730 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: start))
            let palette = ThemePalette.palette(for: day, calendar: calendar)
            XCTAssertNotEqual(palette, previous, "相邻两天重复：\(day)")
            seen.insert(palette)
            previous = palette
        }
        XCTAssertEqual(seen, Set(ThemePalette.allCases))
        XCTAssertEqual(seen.count, 6)
    }

    func testEveryAccentHasAtLeastFourPointFiveContrastAgainstWhite() {
        func linearChannel(_ channel: UInt32) -> Double {
            let encoded = Double(channel & 0xFF) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        func luminance(_ color: UInt32) -> Double {
            0.2126 * linearChannel(color >> 16)
                + 0.7152 * linearChannel(color >> 8) + 0.0722 * linearChannel(color)
        }
        for palette in ThemePalette.allCases {
            XCTAssertGreaterThanOrEqual(1.05 / (luminance(palette.colors.accent) + 0.05), 4.5, palette.title)
            // 备忘录摘要、日期和合并提示使用同一组彩底小字。
            let ink = luminance(ThemeTokens.Color.secondaryText)
            for tint in palette.colors.tints + [0xE3EEFD] {
                XCTAssertGreaterThanOrEqual((luminance(tint) + 0.05) / (ink + 0.05), 4.5, palette.title)
            }
        }
    }

    func testPreferencesDefaultOnAndPersistAcrossInstances() throws {
        let suite = "AppearanceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AppearancePreferences(defaults: defaults)
        let calendar = try calendar()
        let today = try date(12, hour: 16, in: calendar)
        let tomorrow = try date(13, hour: 16, in: calendar)
        XCTAssertTrue(first.dailyThemeEnabled)
        XCTAssertTrue(first.playfulPhrasesEnabled)
        XCTAssertEqual(first.fixedPalette, .lavender)
        XCTAssertNotEqual(first.palette(for: today, calendar: calendar), first.palette(for: tomorrow, calendar: calendar))

        first.dailyThemeEnabled = false
        first.fixedPalette = .mint
        first.playfulPhrasesEnabled = false

        let reopened = AppearancePreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertFalse(reopened.dailyThemeEnabled)
        XCTAssertFalse(reopened.playfulPhrasesEnabled)
        XCTAssertEqual(reopened.palette(for: today, calendar: calendar), .mint)
        XCTAssertEqual(reopened.palette(for: tomorrow, calendar: calendar), .mint)
        reopened.dailyThemeEnabled = true
        XCTAssertEqual(reopened.fixedPalette, .mint)
        XCTAssertFalse(reopened.playfulPhrasesEnabled)
    }

    func testPhraseSelectionUsesInjectedWeightedDraw() throws {
        let calendar = try calendar()
        let time = try date(12, hour: 16, in: calendar)
        let context = PhraseBook.Context(date: time, calendar: calendar)
        let ids = (0..<4).map { ticket in
            PhraseBook.pick(scene: .composerPlaceholder, context: context, recent: []) { range in
                XCTAssertEqual(range, 0..<4)
                return ticket
            }.id
        }
        XCTAssertEqual(ids, ["composer.warm", "composer.warm", "composer.playful", "composer.teasing"])
    }

    func testPhraseExcludesLastEightAndFallsBackWhenTheyExhaustTheScene() throws {
        let calendar = try calendar()
        let time = try date(14, hour: 16, in: calendar)
        let context = PhraseBook.Context(date: time, calendar: calendar)
        let padding = (1...6).map { Optional("unrelated.\($0)") }
        let recent: [String?] = ["composer.warm", "composer.playful", "composer.teasing"] + padding
        let pick = PhraseBook.pick(scene: .composerPlaceholder, context: context, recent: recent) { $0.lowerBound }
        XCTAssertEqual(pick.id, "composer.warm")

        let exhausted = PhraseBook.pick(scene: .composerPlaceholder, context: context,
                                        recent: ["composer.warm", "composer.playful", "composer.teasing"]) { _ in
            XCTFail("没有可用短句时不抽签")
            return 0
        }
        XCTAssertNil(exhausted.id)
        XCTAssertEqual(exhausted.text, PhraseBook.Scene.composerPlaceholder.plainText)
    }

    func testPhraseDisabledReturnsPlainCopyWithoutDrawing() throws {
        let calendar = try calendar()
        let context = PhraseBook.Context(date: try date(14, hour: 16, in: calendar), calendar: calendar)
        let pick = PhraseBook.pick(scene: .voiceStart, context: context, recent: [], enabled: false) { _ in
            XCTFail("关闭俏皮话时不抽签")
            return 0
        }
        XCTAssertNil(pick.id)
        XCTAssertEqual(pick.text, "正在听")
    }

    func testNightAndSensitiveScenesProtectTone() throws {
        let calendar = try calendar()
        let night = PhraseBook.Context(date: try date(14, hour: 23, in: calendar), calendar: calendar)
        let nightEnd = PhraseBook.Context(date: try date(15, hour: 4, in: calendar), calendar: calendar)
        for context in [night, nightEnd] {
            let pick = PhraseBook.pick(scene: .voicePause, context: context, recent: []) { $0.upperBound - 1 }
            XCTAssertEqual(pick.id, "voice.pause.warm")
        }

        var day = PhraseBook.Context(date: try date(14, hour: 16, in: calendar), calendar: calendar)
        let trash = PhraseBook.pick(scene: .trash, context: day, recent: []) { $0.upperBound - 1 }
        XCTAssertEqual(trash.id, "trash.playful")
        day.completedTodoCount = 3
        day.pendingTodoCount = 0
        XCTAssertEqual(PhraseBook.pick(scene: .todosCleared, context: day, recent: []) { $0.upperBound - 1 }.id,
                       "todo.cleared.teasing")
        day.hasOverdueTodos = true
        XCTAssertEqual(PhraseBook.pick(scene: .todosCleared, context: day, recent: []) { $0.upperBound - 1 }.id,
                       "todo.cleared.playful")
        day.hasOverdueTodos = false
        day.hasTodoBacklog = true
        XCTAssertEqual(PhraseBook.pick(scene: .noTodosToday, context: day, recent: []) { $0.upperBound - 1 }.id,
                       "todo.empty.playful")
    }

    func testPhraseConditionsUseTimeWeekendCountsAndEmptyState() throws {
        let calendar = try calendar()
        func last(_ scene: PhraseBook.Scene, _ context: PhraseBook.Context) -> String? {
            PhraseBook.pick(scene: scene, context: context, recent: []) { $0.upperBound - 1 }.id
        }
        let saturday = PhraseBook.Context(date: try date(12, hour: 9, in: calendar), calendar: calendar)
        let monday = PhraseBook.Context(date: try date(14, hour: 9, in: calendar), calendar: calendar)
        XCTAssertEqual(last(.homeGreeting, saturday), "home.morning.weekend")
        XCTAssertEqual(last(.homeGreeting, monday), "home.morning.teasing")

        var afternoon = PhraseBook.Context(date: try date(14, hour: 14, in: calendar), calendar: calendar)
        XCTAssertEqual(last(.homeGreeting, afternoon), "home.afternoon.teasing")
        afternoon.todayIdeaCount = 1
        XCTAssertEqual(last(.savedIdea, afternoon), "saved.playful")
        afternoon.todayIdeaCount = 2
        XCTAssertEqual(last(.savedIdea, afternoon), "saved.teasing")
        afternoon.unfiledCount = 8
        XCTAssertEqual(last(.organizingBacklog, afternoon), "organize.backlog.eight")
        afternoon.unfiledCount = 18
        XCTAssertEqual(last(.organizingBacklog, afternoon), "organize.backlog.warm")
        afternoon.isEmpty = false
        XCTAssertEqual(last(.organizingDone, afternoon), "organize.done.warm")
        afternoon.isEmpty = true
        XCTAssertEqual(last(.organizingDone, afternoon), "organize.done.teasing")
    }

    func testPhrasePresentationKeepsTextUntilAStateOrPeriodChange() throws {
        let calendar = try calendar()
        func context(_ day: Int, _ hour: Int) throws -> PhraseBook.Context {
            PhraseBook.Context(date: try date(day, hour: hour, in: calendar), calendar: calendar)
        }
        var presentation = PhrasePresentation()
        let started = try context(14, 15)
        let first = presentation.text(scene: .voiceStart, context: started, enabled: true) { $0.lowerBound }
        _ = presentation.text(scene: .composerPlaceholder, context: started, enabled: true) { $0.lowerBound }
        let redrawn = presentation.text(scene: .voiceStart, context: try context(14, 16), enabled: true) { _ in
            XCTFail("同一时段的重绘不应重新抽选")
            return 0
        }
        XCTAssertEqual(redrawn, first)
        let changed = presentation.text(scene: .voiceStart, context: started, enabled: true, stateChanged: true) {
            $0.lowerBound
        }
        XCTAssertNotEqual(changed, first)
        let newPeriod = presentation.text(scene: .voiceStart, context: try context(14, 18), enabled: true) {
            $0.lowerBound
        }
        XCTAssertNotEqual(newPeriod, changed)
        XCTAssertEqual(presentation.text(scene: .voiceStart, context: try context(14, 18), enabled: false),
                       PhraseBook.Scene.voiceStart.plainText)
    }

    func testPhrasePresentationKeepsNightGreetingAcrossMidnightAndUpdatesNextNight() throws {
        let calendar = try calendar()
        let late = PhraseBook.Context(date: try date(14, hour: 23, in: calendar), calendar: calendar)
        let afterMidnight = PhraseBook.Context(date: try date(15, hour: 0, in: calendar), calendar: calendar)
        let nextNight = PhraseBook.Context(date: try date(15, hour: 23, in: calendar), calendar: calendar)
        var presentation = PhrasePresentation()
        let before = presentation.text(scene: .homeGreeting, context: late, enabled: true)
        XCTAssertNotEqual(before, PhraseBook.Scene.homeGreeting.plainText)
        XCTAssertEqual(presentation.text(scene: .homeGreeting, context: afterMidnight, enabled: true), before)
        XCTAssertEqual(presentation.text(scene: .homeGreeting, context: nextNight, enabled: true),
                       PhraseBook.Scene.homeGreeting.plainText)
    }
}
