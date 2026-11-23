import CoreText
import SwiftUI
import UIKit

enum Cosmos {
    static let canvas = color(0xF7F4EF)
    static let surface = color(0xFFFDF9)
    static let ink = color(0x36312D)
    static let secondary = color(0x8C827A)
    static let placeholder = color(0x958A80)
    static let line = color(0xE9E1D7)
    static let accent = color(0xA66A4D)
    static let clayInk = color(0x574237)
    static let sandInk = color(0x625043)
    static let danger = color(0x9B5E49)
    static let deletedSurface = color(0xF0ECE6)
    static let deletedNumber = color(0xA69B91)
    static let accessibleInk = color(0x746A61)
    static let accessibleAccent = color(0x9F6247)
    static let palette = ["terracotta", "softTerracotta", "clay", "taupe", "sage", "slate"]

    /// 将设计规范色值统一映射到标准 sRGB。
    static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }

    /// 恢复未知色时沿用黏土色。
    static func planet(_ token: String, increased: Bool = false) -> Color {
        switch token {
        case "terracotta": increased ? accessibleAccent : accent
        case "softTerracotta": color(0xC48A6E)
        case "taupe": color(0xB8A898)
        case "sage": color(0x8E9B90)
        case "slate": color(0x7A8B99)
        case "sand": color(0xE3D9CD)
        default: color(0xD3BDAA)
        }
    }

    static func planetInk(_ token: String) -> Color {
        token == "terracotta" ? surface : (token == "sand" ? sandInk : clayInk)
    }
}

enum CosmosType {
    static let regular = "NotoSansCJKsc-Regular"
    static let medium = "NotoSansCJKsc-Medium"

    /// 注册随包字体，失败时交给 iOS 的中文系统字体。
    static func registerFonts() {
        for name in [regular, medium] {
            if let url = Bundle.main.url(forResource: name, withExtension: "otf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    static func font(_ size: CGFloat, medium useMedium: Bool = false) -> Font {
        let name = useMedium ? medium : regular
        if UIFont(name: name, size: size) != nil { return .custom(name, size: size, relativeTo: .body) }
        return .system(size: size, weight: useMedium ? .medium : .regular)
    }
}

struct RoundControl: View {
    var icon: String
    var label: String
    var filled = false
    var size: CGFloat = 40
    var expands = true
    var action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size >= 50 ? 21 : 17, weight: .regular))
                .foregroundStyle(filled ? Cosmos.surface : Cosmos.ink)
                .frame(width: size, height: size)
                .background(filled ? (contrast == .increased ? Cosmos.accessibleAccent : Cosmos.accent) : Cosmos.surface,
                            in: Circle())
                .frame(minWidth: expands ? 44 : size, minHeight: expands ? 44 : size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct InputDock: View {
    var placeholder: String
    @Binding var text: String
    var onFocus: (Bool) -> Void
    var onSend: () -> Void
    var onSpeak: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(
                contrast == .increased ? Cosmos.accessibleInk : Cosmos.placeholder
            ), axis: .vertical)
            .font(CosmosType.font(14))
            .foregroundStyle(Cosmos.ink)
            .lineLimit(1...3)
            .focused($focused)
            .accessibilityLabel("念头文字")
            .accessibilityIdentifier("idea-input")
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(Cosmos.line.opacity(0.6)))

            let typing = focused || !text.isEmpty
            let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            RoundControl(icon: typing ? "arrow.up" : "mic", label: typing ? "保存文字" : "语音快记",
                         filled: true, size: 58) {
                if typing {
                    guard !isBlank else { return }
                    onSend()
                    if text.isEmpty { focused = false }
                } else { onSpeak() }
            }
            .disabled(typing && isBlank)
            .opacity(typing && isBlank ? 0.48 : 1)
            .accessibilityIdentifier(typing ? "save-text" : "capture-voice")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
        .background(Cosmos.canvas)
        .onChange(of: focused) { _, value in onFocus(value) }
    }
}

struct QuietNotice: View {
    let text: String
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(CosmosType.font(13)).foregroundStyle(Cosmos.ink)
            if let actionLabel, let action {
                Button(actionLabel, action: action)
                    .font(CosmosType.font(13, medium: true))
                    .foregroundStyle(Cosmos.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, action == nil ? 8 : 0)
        .background(Cosmos.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Cosmos.line))
        .padding(.horizontal, 22)
    }
}
