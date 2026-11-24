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
    var maximumHeight: CGFloat? = nil
    var onExpanded: (Bool) -> Void = { _ in }
    var voice: VoiceCaptureState? = nil

    @State private var focused = false
    @State private var page = DockPage()
    @State private var editor = DockEditorHandle()
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.openURL) private var openURL

    private var showingVoice: Bool { voice?.isCapturing == true }
    private var editingVoice: Bool {
        guard let voice else { return false }
        return voice.canSave || (voice.phase == .editing && !voice.draft.text.isEmpty)
    }
    private var field: Binding<String> {
        if let voice, showingVoice || editingVoice {
            return Binding(get: { voice.draft.text }, set: { voice.updateText($0) })
        }
        return $text
    }
    private var typing: Bool { !showingVoice && (focused || !field.wrappedValue.isEmpty) }
    private var heightLimit: CGFloat { max(58, maximumHeight ?? 58) }
    private var rows: Int { max(1, Int((heightLimit - 42) / lineHeight)) }
    private var expanded: Bool { typing && heightLimit > 58 && (page.lines >= rows || page.number > 1) }
    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }
    private var microphoneActive: Bool { voice?.phase == .recording }
    private var voiceNotice: String? {
        guard let voice, !showingVoice, !voice.canSwitchToText else { return nil }
        return voice.notice ?? (voice.draftWriteFailed ? "暂时没能自动保留草稿。" : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !expanded, let voice, voice.canSwitchToText, voice.notice != nil { recoveryActions(voice) }
            if !expanded, let notice = voiceNotice {
                Text(notice)
                    .font(CosmosType.font(11)).foregroundStyle(secondary)
                    .padding(.horizontal, 22).padding(.bottom, 4)
                    .accessibilityIdentifier("voice-status")
            }
            HStack(alignment: .bottom, spacing: 12) {
                writingSurface
                if typing {
                    RoundControl(icon: "arrow.up", label: "保存文字", filled: true, size: 58, action: send)
                        .disabled(!page.hasText && field.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(page.hasText || !field.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 1 : 0.48)
                        .accessibilityIdentifier("save-text")
                } else {
                    microphone
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, focused ? 0 : 6)
        }
        .background(Cosmos.canvas)
        .overlay(alignment: .bottomLeading) {
            if showingVoice {
                Text(voice?.notice ?? (voice?.phase == .finalizing ? "正在收好…" :
                    voice?.accessibilityRecording == true ? "再次激活结束录音" : "松手结束"))
                    .font(CosmosType.font(11)).foregroundStyle(secondary)
                    .padding(.leading, 22)
                    .offset(y: 11)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("voice-status")
            }
        }
        .onChange(of: focused) { _, value in onFocus(value) }
        .onChange(of: expanded, initial: true) { _, value in onExpanded(value) }
    }

    /// 输入栏的宽度及发送位置固定，只有左侧写作面原地向上长。
    private var writingSurface: some View {
        let fieldHeight = expanded ? heightLimit : min(heightLimit, max(56, CGFloat(page.lines) * lineHeight + 34))
        let editorHeight = min(CGFloat(expanded ? rows : page.lines) * lineHeight, max(lineHeight, fieldHeight - 20))
        let topInset = expanded ? 28 : (fieldHeight - editorHeight) / 2
        let outline = RoundedRectangle(cornerRadius: expanded ? 24 : 30)
        return ZStack(alignment: .topLeading) {
            DockTextEditor(text: field, handle: editor, editable: !showingVoice,
                           usesVoiceDraft: showingVoice || editingVoice, fontSize: fontSize, lineHeight: lineHeight, rows: showingVoice ? min(rows, 3) : rows,
                           placeholder: placeholder, onFocus: { focused = $0 }, onPage: { page = $0 })
                .frame(height: editorHeight)
                .padding(.horizontal, 21)
                .padding(.top, topInset)
            if field.wrappedValue.isEmpty, !focused {
                Text(showingVoice ? "正在聆听…" : placeholder)
                    .font(CosmosType.font(14))
                    .foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.placeholder)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 21)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if expanded {
                Text("\(page.number)")
                    .font(CosmosType.font(11)).foregroundStyle(secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .allowsHitTesting(false)
                    .accessibilityLabel("第\(page.number)页")
                    .accessibilityIdentifier("idea-input-page")
            }
        }
        .frame(height: fieldHeight)
        .background(Cosmos.surface, in: outline)
        .overlay { outline.strokeBorder(focused ? Cosmos.thoughtStroke : Cosmos.line.opacity(0.7)).allowsHitTesting(false) }
        .overlay(alignment: .bottom) {
            if expanded, let notice = voiceNotice {
                Text(notice)
                    .font(CosmosType.font(11)).foregroundStyle(secondary).lineLimit(1)
                    .padding(.horizontal, 21).padding(.bottom, 3)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("voice-status")
            }
        }
        .contentShape(outline)
        .onTapGesture {
            if !showingVoice { editor.beginEditing() }
        }
    }

    /// 录音期间变更颜色和无障碍标签，始终保留接收原始触点的控件。
    private var microphone: some View {
        let ending = voice?.accessibilityRecording == true
        return Image(systemName: "mic")
            .font(.system(size: 21))
            .foregroundStyle(Cosmos.surface)
            .frame(width: 58, height: 58)
            .background(contrast == .increased ? Cosmos.accessibleAccent :
                microphoneActive ? Cosmos.color(0xC48A6E) : Cosmos.accent, in: Circle())
            .scaleEffect(microphoneActive && !reduceMotion ? 1.08 : 1)
            .background {
                if microphoneActive {
                    TimelineView(.animation(paused: reduceMotion)) { context in
                        let elapsed = context.date.timeIntervalSinceReferenceDate
                        let phase = reduceMotion ? 0.0 : (1 + sin(elapsed * .pi)) / 2
                        Circle().stroke(Cosmos.accent.opacity(0.18 - phase * 0.08))
                            .scaleEffect(1.18 + phase * 0.16)
                    }
                    .accessibilityHidden(true)
                }
            }
            .accessibilityHidden(true)
            .overlay {
                VoicePressControl(label: ending ? "结束录音" : "按住说话",
                                  hint: ending ? nil : "双击可开始录音",
                                  identifier: "capture-voice",
                                  enabled: voice?.phase != .finalizing &&
                                      (voice?.canSwitchToText != true || voice?.notice == nil),
                                  onPress: onSpeak)
            }
    }

    /// 权限失败用原输入栏内的轻提示提供设置、继续文字输入与取消。
    private func recoveryActions(_ capture: VoiceCaptureState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(capture.notice ?? "")
                .font(CosmosType.font(11)).foregroundStyle(secondary)
                .accessibilityIdentifier("voice-status")
            HStack(spacing: 18) {
                if capture.phase == .denied || capture.phase == .restricted {
                    Button("去设置") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        capture.willOpenSettings()
                        openURL(url)
                    }
                    .frame(minHeight: 44)
                }
                if capture.phase == .draftUnavailable {
                    Button("再试一次") { capture.open() }
                        .frame(minHeight: 44)
                }
                Button("改用文字") {
                    capture.useEditableText()
                    editor.beginEditing()
                }
                .frame(minHeight: 44)
                Button("取消") { capture.dismissNotice() }
                    .frame(minHeight: 44)
            }
            .font(CosmosType.font(13)).foregroundStyle(Cosmos.ink).buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
    }

    /// 先让系统结束候选组合，再把完整草稿提交给当前归属。
    private func send() {
        editor.commitComposition()
        if editingVoice {
            if voice?.confirmSave() == true { editor.endEditing() }
        } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onSend()
            if text.isEmpty { editor.endEditing() }
        }
    }
}

private struct DockPage: Equatable {
    var number = 1
    var lines = 1
    var hasText = false
}

/// UIKit 保留实际的选区、输入法组合和粘贴，SwiftUI 只负责外框。
@MainActor
private final class DockEditorHandle {
    weak var view: DockTextView?

    /// 点输入栏或选择文字录入时，直接请求原生编辑器获取焦点。
    func beginEditing() {
        guard let view, view.window != nil, view.isEditable, !view.isFirstResponder else { return }
        view.becomeFirstResponder()
    }

    /// 保存成功后主动收起键盘。
    func endEditing() {
        view?.resignFirstResponder()
    }

    func commitComposition() {
        guard let view else { return }
        if view.markedTextRange != nil { view.unmarkText() }
        (view.delegate as? DockTextEditor.Coordinator)?.commit(view)
    }
}

/// 禁止 UITextView 为跟随插入点改变可视位置。超出本页的字仍在草稿内。
private final class DockTextView: UITextView {
    var didLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        if contentOffset != .zero { contentOffset = .zero }
        didLayout?()
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        super.setContentOffset(.zero, animated: false)
    }

    override func scrollRangeToVisible(_ range: NSRange) {}
}

private struct DockTextEditor: UIViewRepresentable {
    @Binding var text: String
    var handle: DockEditorHandle
    var editable: Bool
    var usesVoiceDraft: Bool
    var fontSize: CGFloat
    var lineHeight: CGFloat
    var rows: Int
    var placeholder: String
    var onFocus: (Bool) -> Void
    var onPage: (DockPage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> DockTextView {
        let view = DockTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.isScrollEnabled = false
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = .zero
        view.textContainer.widthTracksTextView = true
        view.textContainer.heightTracksTextView = false
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.tintColor = UIColor(Cosmos.accent)
        view.keyboardDismissMode = .none
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swipe(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        let coordinator = context.coordinator
        view.didLayout = { [weak view, weak coordinator] in
            if let view { coordinator?.layout(view) }
        }
        handle.view = view
        return view
    }

    func updateUIView(_ view: DockTextView, context: Context) {
        context.coordinator.update(self, view: view)
    }

    /// 文档前缀只在手动翻页或几何变化时切换，UIKit 持有本页及其后的全文。
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        private var parent: DockTextEditor
        private var pageStarts = [0]
        private var prefix = ""
        private var suffix = ""
        private var nextOffset: Int?
        private var laidOutWidth: CGFloat = 0
        private var priorRows = 0
        private var priorLineHeight: CGFloat = 0
        private var priorFontSize: CGFloat = 0
        private var sentPage = DockPage()
        private var pendingPage = DockPage()
        private var applyingUpdate = false
        private var displaysVoiceDraft: Bool
        private var mask = CAShapeLayer()

        init(_ parent: DockTextEditor) {
            self.parent = parent
            self.displaysVoiceDraft = parent.usesVoiceDraft
        }

        private var attributes: [NSAttributedString.Key: Any] {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = parent.lineHeight
            style.maximumLineHeight = parent.lineHeight
            style.lineBreakMode = .byWordWrapping
            let font = UIFont(name: CosmosType.regular, size: parent.fontSize) ?? .systemFont(ofSize: parent.fontSize)
            return [.font: font, .paragraphStyle: style, .foregroundColor: UIColor(Cosmos.ink)]
        }

        /// UIKit 持有正在编辑的文本。SwiftUI 的回显可能落后于当前插入点。
        func update(_ parent: DockTextEditor, view: DockTextView) {
            self.parent = parent
            let editabilityChanged = view.isEditable != parent.editable
            if editabilityChanged { view.isEditable = parent.editable }
            if view.isSelectable != parent.editable { view.isSelectable = parent.editable }
            view.isAccessibilityElement = true
            view.accessibilityLabel = parent.editable ? "念头文字" : "正在转写"
            view.accessibilityHint = parent.editable ? parent.placeholder : nil
            view.accessibilityIdentifier = parent.editable ? "idea-input" : "idea-input-transcript"

            if view.markedTextRange == nil {
                let sourceChanged = displaysVoiceDraft != parent.usesVoiceDraft
                let canReplace = !view.isFirstResponder || sourceChanged || editabilityChanged
                let fontChanged = priorFontSize != parent.fontSize || priorLineHeight != parent.lineHeight
                if canReplace && (sourceChanged || parent.text != prefix + suffix) {
                    pageStarts = [0]
                    setDocument(parent.text, in: view)
                } else if fontChanged {
                    // 只更新排版，保留原生选区和当前文本。
                    let style = attributes
                    view.textStorage.addAttributes(style, range: NSRange(location: 0, length: view.textStorage.length))
                    view.typingAttributes = style
                }
                displaysVoiceDraft = parent.usesVoiceDraft
            }
            layout(view)
        }

        /// 保留本页范围内的原生选区，普通视图更新不会重设插入点。
        private func setDocument(_ document: String, in view: DockTextView) {
            let source = document as NSString
            let start = min(pageStarts.last ?? 0, source.length)
            prefix = source.substring(to: start)
            suffix = source.substring(from: start)
            let selection = view.selectedRange
            applyingUpdate = true
            view.attributedText = NSAttributedString(string: suffix, attributes: attributes)
            view.typingAttributes = attributes
            let length = (suffix as NSString).length
            let location = min(selection.location, length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
            applyingUpdate = false
        }

        /// 候选中的文字只用于呈现。用户确认候选后才改写完整绑定。
        func commit(_ view: DockTextView) {
            guard !applyingUpdate, view.markedTextRange == nil else { return }
            let current = view.text ?? ""
            // 直接收起键盘时，不能把 UIKit 尚未刷新的旧内容写回已清空的草稿。
            guard current != suffix else { return }
            suffix = current
            let value = prefix + suffix
            if value != parent.text { parent.text = value }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard let view = textView as? DockTextView else { return }
            commit(view)
            layout(view)
        }

        /// 某些输入法确认候选时只通知选区变化，等系统结束组合后再同步。
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !applyingUpdate, let view = textView as? DockTextView else { return }
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.commit(view)
            }
        }

        /// SwiftUI 只接收实际焦点。键盘改变布局时，更新过程不发起焦点操作。
        func textViewDidBeginEditing(_ textView: UITextView) {
            reportFocus(true, from: textView)
        }

        /// 提交最后一份原生文本并同步收起后的焦点状态。
        func textViewDidEndEditing(_ textView: UITextView) {
            if let view = textView as? DockTextView { commit(view) }
            reportFocus(false, from: textView)
        }

        /// 等当前 UIKit 回调结束，只发布当时仍有效的焦点。
        private func reportFocus(_ focused: Bool, from textView: UITextView) {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let textView, textView.isFirstResponder == focused else { return }
                self?.parent.onFocus(focused)
            }
        }

        /// 依据当前键盘和字体几何计算可见行，变化时重新测量已经抵达的页。
        func layout(_ view: DockTextView) {
            guard !applyingUpdate, view.bounds.width > 1 else { return }
            let width = view.textContainer.size.width
            guard width.isFinite, width > 1 else { return }
            if abs(width - laidOutWidth) > 0.5 || priorRows != parent.rows
                || priorLineHeight != parent.lineHeight || priorFontSize != parent.fontSize {
                guard view.markedTextRange == nil else { return }
                let oldPage = pageStarts.count
                laidOutWidth = width
                priorRows = parent.rows
                priorLineHeight = parent.lineHeight
                priorFontSize = parent.fontSize
                if oldPage > 1 {
                    rebuildPreviousPages(in: view, page: oldPage, width: width)
                }
            }
            let summary = measure(view.layoutManager, container: view.textContainer, text: view.text ?? "")
            nextOffset = summary.next
            updateClipping(summary, in: view)
            view.accessibilityValue = parent.editable ? prefix + (view.text ?? "") : view.text
            view.accessibilityCustomActions = parent.editable ? pageActions(view) : []
            let result = DockPage(number: pageStarts.count, lines: summary.lines,
                                  hasText: !(prefix + (view.text ?? "")).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            guard result != pendingPage else { return }
            pendingPage = result
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingPage != self.sentPage else { return }
                self.sentPage = self.pendingPage
                self.parent.onPage(self.sentPage)
            }
        }

        /// 逐页重新布置已翻到的位置，包含宽度、行高和键盘空间变化。
        private func rebuildPreviousPages(in view: DockTextView, page: Int, width: CGFloat) {
            let document = prefix + suffix
            let source = document as NSString
            let storage = NSTextStorage()
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            pageStarts = [0]
            for _ in 1..<page {
                let start = pageStarts.last ?? 0
                let remaining = source.substring(from: start)
                storage.setAttributedString(NSAttributedString(string: remaining, attributes: attributes))
                guard let next = measure(manager, container: container, text: remaining).next else { break }
                pageStarts.append(start + next)
            }
            setDocument(document, in: view)
        }

        private struct MeasuredPage {
            var lines = 1
            var next: Int?
            var shortenedLastLine: CGRect?
        }

        /// 每页保留原文 UTF-16 边界。标点后不足一小段时把该段连到下一页。
        private func measure(_ manager: NSLayoutManager, container: NSTextContainer, text: String) -> MeasuredPage {
            let source = text as NSString
            guard source.length > 0 else { return MeasuredPage() }
            let measuredRect = CGRect(x: 0, y: 0, width: container.size.width,
                                      height: CGFloat(parent.rows + 1) * parent.lineHeight)
            manager.ensureLayout(forBoundingRect: measuredRect, in: container)
            let glyphRange = manager.glyphRange(forBoundingRect: measuredRect, in: container)
            var count = 0
            var lastLine = NSRange()
            var lastRect = CGRect.zero
            manager.enumerateLineFragments(forGlyphRange: glyphRange) { rect, _, _, glyphs, stop in
                count += 1
                lastLine = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                lastRect = rect
                if count == self.parent.rows { stop.pointee = true }
            }
            guard count > 0 else { return MeasuredPage() }
            let end = min(NSMaxRange(lastLine), source.length)
            if count < parent.rows {
                return MeasuredPage(lines: min(parent.rows, count + (text.hasSuffix("\n") ? 1 : 0)))
            }
            guard end < source.length else { return MeasuredPage(lines: count) }
            let line = source.substring(with: lastLine)
            guard let punctuation = line.lastIndex(where: \.isPunctuation) else {
                return MeasuredPage(lines: count, next: end)
            }
            let stop = line.index(after: punctuation)
            let tail = line[stop...]
            guard (1...3).contains(tail.count), tail.allSatisfy({ $0.isLetter || $0.isNumber }) else {
                return MeasuredPage(lines: count, next: end)
            }
            let boundary = lastLine.location + line[..<stop].utf16.count
            let included = NSRange(location: lastLine.location, length: boundary - lastLine.location)
            let glyphs = manager.glyphRange(forCharacterRange: included, actualCharacterRange: nil)
            let drawn = manager.boundingRect(forGlyphRange: glyphs, in: container)
            let clipped = CGRect(x: max(0, drawn.minX - 1), y: lastRect.minY,
                                 width: drawn.width + 2, height: lastRect.height)
            return MeasuredPage(lines: count, next: boundary, shortenedLastLine: clipped)
        }

        private func updateClipping(_ page: MeasuredPage, in view: DockTextView) {
            guard let tail = page.shortenedLastLine else {
                view.layer.mask = nil
                return
            }
            let path = UIBezierPath(rect: CGRect(x: 0, y: 0, width: view.bounds.width, height: tail.minY))
            path.append(UIBezierPath(rect: tail))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.frame = view.bounds
            mask.path = path.cgPath
            view.layer.mask = mask
            CATransaction.commit()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.editable, let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view as? DockTextView, view.isFirstResponder else { return false }
            let velocity = pan.velocity(in: view)
            return abs(velocity.y) > abs(velocity.x)
                && (velocity.y < 0 ? nextOffset != nil : pageStarts.count > 1)
        }

        @objc func swipe(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .ended, let view = recognizer.view as? DockTextView else { return }
            let dy = recognizer.translation(in: view).y
            if abs(dy) >= 22 { turnPage(forward: dy < 0, in: view) }
        }

        /// 翻页只来自轻扫或 VoiceOver 的等价操作，键盘始终保持原焦点。
        @discardableResult
        private func turnPage(forward: Bool, in view: DockTextView) -> Bool {
            if view.markedTextRange != nil { view.unmarkText() }
            commit(view)
            layout(view)
            if forward {
                guard let nextOffset else { return false }
                pageStarts.append((pageStarts.last ?? 0) + nextOffset)
            } else {
                guard pageStarts.count > 1 else { return false }
                pageStarts.removeLast()
            }
            let document = prefix + suffix
            setDocument(document, in: view)
            layout(view)
            view.selectedRange = NSRange(location: nextOffset ?? (view.text as NSString).length, length: 0)
            return true
        }

        private func pageActions(_ view: DockTextView) -> [UIAccessibilityCustomAction] {
            var actions: [UIAccessibilityCustomAction] = []
            if nextOffset != nil {
                actions.append(UIAccessibilityCustomAction(name: "下一页") { [weak self, weak view] _ in
                    guard let view else { return false }
                    return self?.turnPage(forward: true, in: view) ?? false
                })
            }
            if pageStarts.count > 1 {
                actions.append(UIAccessibilityCustomAction(name: "上一页") { [weak self, weak view] _ in
                    guard let view else { return false }
                    return self?.turnPage(forward: false, in: view) ?? false
                })
            }
            return actions
        }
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
