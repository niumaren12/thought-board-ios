import Foundation

/// 外观偏好保存在本机，独立于念头数据库。
struct AppearancePreferences {
    private enum Key {
        static let dailyTheme = "appearance.dailyTheme"
        static let fixedPalette = "appearance.fixedPalette"
        static let playfulPhrases = "appearance.playfulPhrases"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var dailyThemeEnabled: Bool {
        get { defaults.object(forKey: Key.dailyTheme) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.dailyTheme) }
    }

    var fixedPalette: ThemePalette {
        get {
            defaults.string(forKey: Key.fixedPalette).flatMap(ThemePalette.init(rawValue:)) ?? .lavender
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.fixedPalette) }
    }

    var playfulPhrasesEnabled: Bool {
        get { defaults.object(forKey: Key.playfulPhrases) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.playfulPhrases) }
    }

    /// 切换日历日或回到前台时可用当前日期重新计算。
    func palette(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> ThemePalette {
        dailyThemeEnabled ? ThemePalette.palette(for: date, calendar: calendar) : fixedPalette
    }
}
