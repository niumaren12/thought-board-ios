/// 设计稿中的固定色与尺寸。尺寸以点为单位，文字字号供动态字体缩放。
enum ThemeTokens {
    enum Color {
        static let mainText: UInt32 = 0x1F1F24
        static let secondaryText: UInt32 = 0x4B4B55
        static let tertiaryText: UInt32 = 0x6B6B73
        static let danger: UInt32 = 0xB4452F
        static let anytime: UInt32 = 0xF1F0EE
        static let morning: UInt32 = 0xFDE9E1
        static let afternoon: UInt32 = 0xE3EEFD
        static let evening: UInt32 = 0xE9E4FB
        static let card: UInt32 = 0xFFFFFF
        static let selectedCard: UInt32 = 0xF1EEFC
        static let darkControl = mainText
    }

    struct TextStyle {
        let size: Double
        let weight: Int
    }

    enum Typography {
        static let title = TextStyle(size: 30, weight: 700)
        static let topTab = TextStyle(size: 28, weight: 600)
        static let cardTitle = TextStyle(size: 15, weight: 500)
        static let cardCaption = TextStyle(size: 12, weight: 400)
        static let capsule = TextStyle(size: 13, weight: 400)
        static let button = TextStyle(size: 16, weight: 600)
        static let hint = TextStyle(size: 14, weight: 400)
        static let bottomTab = TextStyle(size: 11, weight: 400)
    }

    enum Layout {
        static let horizontalInset: Double = 22
        static let topContentStart: Double = 54
        static let minimumTapSize: Double = 44
        static let cardHeight: Double = 52
        static let cardCornerRadius: Double = 16
        static let cardSpacing: Double = 10
        static let cardShadowRadius: Double = 3
        static let cardShadowOffsetY: Double = 1
        static let cardShadowOpacity: Double = 0.05
        static let cardIconBackgroundSize: Double = 32
        static let cardIconSize: Double = 16
        static let selectionCircleSize: Double = 24
        static let selectionStroke: Double = 2
        static let groupCapsuleHeight: Double = 30
        static let bottomBarHeight: Double = 64
        static let bottomBarCornerRadius: Double = 32
        static let bottomBarInset: Double = 28
        static let bottomBarIconSize: Double = 22
        static let composerHeight: Double = 56
        static let composerBottomInset: Double = 104
        static let sheetCornerRadius: Double = 28
        static let sheetHandleWidth: Double = 40
        static let sheetHandleHeight: Double = 5
        static let sheetScrimOpacity: Double = 0.45
        static let primaryButtonHeight: Double = 52
    }
}
