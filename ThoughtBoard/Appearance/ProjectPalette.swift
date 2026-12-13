/// 保留旧项目颜色标识。每次打开表单仅打乱一次，已有项目的颜色固定在首位。
struct ProjectPalette {
    static let swatches: [(token: String, label: String, rgb: UInt32)] = [
        ("terracotta", "陶土", 0xA66A4D), ("softTerracotta", "浅陶土", 0xC48A6E),
        ("clay", "黏土", 0xD3BDAA), ("taupe", "灰褐", 0xB8A898),
        ("sage", "鼠尾草", 0x8E9B90), ("slate", "石板蓝", 0x7A8B99),
        ("coral", "珊瑚", 0xD69390), ("apricot", "杏子", 0xDFAB81),
        ("honey", "蜂蜜", 0xDBBD75), ("olive", "橄榄", 0xA7B382),
        ("mint", "薄荷", 0x79B5A1), ("lake", "湖绿", 0x73A5A7),
        ("mist", "雾蓝", 0x84ADCB), ("indigo", "靛蓝", 0x8595C4),
        ("wisteria", "藤紫", 0x9C92BF), ("lilac", "丁香", 0xBEA3CB),
        ("rose", "玫瑰", 0xBE859D), ("cocoa", "可可", 0x9D7D72)
    ]
    private var previous: [String] = []

    mutating func next(current: String?) -> [String] {
        var tokens = Self.swatches.map { $0.token }.filter { $0 != current }.shuffled()
        if let fresh = tokens.firstIndex(where: { !previous.contains($0) }) {
            tokens.swapAt(0, fresh)
        }
        if let current { tokens.insert(current, at: 0) }
        previous = Array(tokens.prefix(6))
        return tokens
    }
}
