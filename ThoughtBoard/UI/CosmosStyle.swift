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
    static let thoughtStroke = color(0xE3D9CD)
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

    /// 首页统一使用暖色实心轮廓，保留已存的项目色值给编辑和详情。
    static func homeProjectFill(_ token: String, increased: Bool) -> Color {
        if increased { return accessibleAccent }
        return switch token {
        case "terracotta": accent
        case "softTerracotta": color(0xC48A6E)
        case "taupe": color(0x9D7966)
        case "sage": color(0xAB7B62)
        case "slate": color(0x986F63)
        case "sand": color(0xBB866C)
        default: color(0xB5795C)
        }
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
    var onSpeak: (VoicePressEvent) -> Void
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
            if typing {
                RoundControl(icon: "arrow.up", label: "保存文字", filled: true, size: 58) {
                    guard !isBlank else { return }
                    onSend()
                    if text.isEmpty { focused = false }
                }
                .disabled(isBlank)
                .opacity(isBlank ? 0.48 : 1)
                .accessibilityIdentifier("save-text")
            } else {
                Image(systemName: "mic")
                    .font(.system(size: 21))
                    .foregroundStyle(Cosmos.surface)
                    .frame(width: 58, height: 58)
                    .background(contrast == .increased ? Cosmos.accessibleAccent : Cosmos.accent, in: Circle())
                    .accessibilityHidden(true)
                    .overlay {
                        VoicePressControl(label: "按住说话", hint: "双击可开始录音",
                                          identifier: "capture-voice", onPress: onSpeak)
                    }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
        .background(Cosmos.canvas)
        .onChange(of: focused) { _, value in onFocus(value) }
    }
}

/// 同一 UIKit 控件持续接收触摸，手指移出按钮后松开也会结束录音。
struct VoicePressControl: UIViewRepresentable {
    let label: String
    var hint: String?
    let identifier: String
    var enabled = true
    let onPress: (VoicePressEvent) -> Void

    func makeUIView(context: Context) -> PressButton {
        PressButton(type: .custom)
    }

    func updateUIView(_ button: PressButton, context: Context) {
        button.onPress = onPress
        button.isEnabled = enabled
        button.accessibilityLabel = label
        button.accessibilityHint = hint
        button.accessibilityIdentifier = identifier
    }

    final class PressButton: UIButton {
        var onPress: ((VoicePressEvent) -> Void)?
        private var isHoldingVoiceTouch = false

        /// 按下时立即开始；直到系统交付结束或取消，持续跟踪原始触点。
        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard !isHoldingVoiceTouch else { return false }
            isHoldingVoiceTouch = true
            onPress?(.began)
            return true
        }

        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            super.endTracking(touch, with: event)
            endPress(.ended)
        }

        override func cancelTracking(with event: UIEvent?) {
            super.cancelTracking(with: event)
            endPress(.cancelled)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil, isHoldingVoiceTouch {
                isHoldingVoiceTouch = false
                let handler = onPress
                Task { @MainActor in handler?(.cancelled) }
            }
        }

        override func accessibilityActivate() -> Bool {
            guard isEnabled else { return false }
            onPress?(.accessibilityActivate)
            return true
        }

        private func endPress(_ event: VoicePressEvent) {
            guard isHoldingVoiceTouch else { return }
            isHoldingVoiceTouch = false
            onPress?(event)
        }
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
