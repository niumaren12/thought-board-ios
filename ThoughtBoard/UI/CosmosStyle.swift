import CoreText
import SwiftUI
import UIKit

/// 相邻日期使用短时间文案，更早的记录使用本机日期格式。
func ideaTimeLabel(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return Date.now.timeIntervalSince(date) < 60 ? "刚刚" : "今天" }
    if calendar.isDateInYesterday(date) { return "昨天" }
    return date.formatted(date: .abbreviated, time: .omitted)
}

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
    @Environment(\.isEnabled) private var enabled

    private var background: Color {
        guard filled else { return Cosmos.surface }
        guard enabled else { return Cosmos.deletedNumber }
        return contrast == .increased ? Cosmos.accessibleAccent : Cosmos.accent
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size >= 50 ? 21 : 17, weight: .regular))
                .foregroundStyle(filled ? Cosmos.surface : Cosmos.ink)
                .frame(width: size, height: size)
                .background(background, in: Circle())
                .frame(minWidth: expands ? 44 : size, minHeight: expands ? 44 : size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct InputDock: View {
    var placeholder: String
    let capture: VoiceCaptureState
    var onFocus: (Bool) -> Void
    var maximumHeight: CGFloat
    var upperContentHeight: CGFloat = 0
    var onExpanded: (Bool) -> Void = { _ in }
    var onContentsChanged: (Bool) -> Void = { _ in }
    var inputIdentifier = "idea-input"
    var microphoneSize: CGFloat = 56
    var horizontalInset: CGFloat = 22

    @State private var focused = false
    @State private var viewport = DockViewport()
    @State private var quickStatusHeight: CGFloat = 44
    @State private var editor = DockEditorHandle()
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
    @Environment(\.colorSchemeContrast) private var contrast

    private var singleRowHeight: CGFloat { microphoneSize }
    private let verticalInset: CGFloat = 34
    private var outerInset: CGFloat { focused ? 0 : 6 }
    // 上限来自父视图提供的实际写作区，录音时与键盘显示时使用相同的边界规则。
    private var heightLimit: CGFloat {
        let statusSpace = capture.isQuickCapture ? quickStatusHeight + 4 : 0
        return max(singleRowHeight, maximumHeight - 2 * outerInset - statusSpace)
    }
    private var editorHeight: CGFloat { min(max(lineHeight, viewport.contentHeight), heightLimit - verticalInset) }
    private var fieldHeight: CGFloat { max(singleRowHeight, editorHeight + verticalInset) }
    private var fillsWritingArea: Bool { fieldHeight >= heightLimit - 0.5 && fieldHeight > singleRowHeight }
    private var coversUpperContent: Bool {
        fieldHeight > singleRowHeight && fieldHeight >= heightLimit - upperContentHeight - 0.5
    }
    private var pageNumber: Int { 1 + Int(max(0, viewport.offset) / editorHeight) }
    private var visibleLine: Int { 1 + Int((max(0, viewport.offset) + 0.5) / lineHeight) }
    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }
    private var canSend: Bool { !capture.isCapturing && (viewport.hasText || capture.canSave) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if capture.isQuickCapture {
                quickVoiceStatus
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { quickStatusHeight = $0 }
            }
            HStack(alignment: .bottom, spacing: 12) {
                writingSurface
                if capture.isQuickCapture {
                    Button("结束", action: capture.endQuickCapture)
                        .font(CosmosType.font(13, medium: true))
                        .frame(width: microphoneSize, height: microphoneSize)
                        .foregroundStyle(Cosmos.surface)
                        .background(Cosmos.accessibleAccent, in: Circle())
                        .buttonStyle(.plain)
                        .disabled(capture.phase == .finalizing)
                        .accessibilityIdentifier("voice-quick-stop")
                } else {
                    InlineVoiceButton(capture: capture, size: microphoneSize, identifier: "capture-voice", onPress: press)
                }
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.vertical, outerInset)
        .overlay(alignment: .topTrailing) {
            if !capture.isQuickCapture, let status = capture.inlineStatus {
                Text(status).font(CosmosType.font(12))
                    .foregroundStyle(Cosmos.accessibleInk)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Cosmos.surface, in: Capsule())
                    .padding(.trailing, horizontalInset)
                    .offset(y: fieldHeight + 23 >= heightLimit ? 4 : -23)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("voice-status")
            }
        }
        .onChange(of: focused) { _, value in onFocus(value) }
        .onChange(of: coversUpperContent, initial: true) { _, value in onExpanded(value) }
        .onChange(of: viewport.containsCharacters, initial: true) { _, value in onContentsChanged(value) }
        .task(id: capture.keyboardRequest) {
            if capture.takeKeyboardRequest() { editor.requestFocus() }
        }
    }

    private var quickVoiceStatus: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").foregroundStyle(Cosmos.accessibleAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(capture.phase == .recording ? "正在听" : (capture.inlineStatus ?? "准备收音…"))
                    .font(CosmosType.font(13, medium: true))
                    .accessibilityIdentifier("voice-quick-status")
                if let notice = capture.notice, capture.phase == .recording {
                    Text(notice).font(CosmosType.font(12)).foregroundStyle(secondary)
                }
            }
            Spacer(minLength: 4)
            Button("取消", action: capture.cancelQuickCapture)
                .font(CosmosType.font(13))
                .foregroundStyle(Cosmos.accessibleInk)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityIdentifier("voice-quick-cancel")
        }
        .padding(.horizontal, 12)
        .background(Cosmos.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }

    private var writingSurface: some View {
        let topInset = fillsWritingArea ? 24 : (fieldHeight - editorHeight) / 2
        let outline = RoundedRectangle(cornerRadius: fillsWritingArea ? 24 : 30)
        return ZStack(alignment: .bottomTrailing) {
            ZStack(alignment: .topLeading) {
                DockTextEditor(text: Binding(get: { capture.draft.text }, set: capture.updateText),
                               handle: editor, usesVoiceDraft: capture.isCapturing,
                               fontSize: fontSize, lineHeight: lineHeight, viewportHeight: editorHeight,
                               placeholder: placeholder, onFocus: { focused = $0 }, onLayout: { viewport = $0 },
                               identifier: inputIdentifier)
                    .frame(height: editorHeight)
                    .padding(.leading, 21)
                    .padding(.trailing, 54)
                    .padding(.top, topInset)
                if capture.draft.text.isEmpty, !focused {
                    Text(placeholder)
                        .font(CosmosType.font(14))
                        .foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.placeholder)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, 21).padding(.trailing, 54)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if fillsWritingArea {
                    Text("\(pageNumber)")
                        .font(CosmosType.font(11)).foregroundStyle(secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                        .allowsHitTesting(false)
                        .accessibilityLabel("第\(pageNumber)页")
                        .accessibilityValue("第\(visibleLine)行")
                        .accessibilityIdentifier("idea-input-page")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(outline)
            .onTapGesture { if !capture.isCapturing { editor.beginEditing() } }

            RoundControl(icon: "arrow.up", label: "保存文字", filled: true, size: 44, action: send)
                .disabled(!canSend)
                .padding(6)
                .accessibilityIdentifier("save-text")
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: fieldHeight, alignment: .topLeading)
        .background(Cosmos.surface, in: outline)
        .overlay { outline.strokeBorder(focused ? Cosmos.thoughtStroke : Cosmos.line.opacity(0.7)).allowsHitTesting(false) }
    }

    /// 开麦前先将输入法正在组合的文字合并进同一份草稿。
    private func press(_ event: VoicePressEvent) {
        if event == .began || (event == .accessibilityActivate && !capture.accessibilityRecording) {
            editor.commitComposition()
        }
        capture.press(event)
    }

    /// 先结束输入法候选组合，再保存共享草稿。
    private func send() {
        editor.commitComposition()
        guard capture.confirmSave() else { return }
        editor.endEditing()
        capture.open()
    }
}

private struct DockViewport: Equatable {
    var contentHeight: CGFloat = 0
    var offset: CGFloat = 0
    var hasText = false
    var containsCharacters = false
}

/// 键盘、系统听写、粘贴和发送都使用同一个原生编辑器。
@MainActor
private final class DockEditorHandle {
    weak var view: DockTextView?
    private var pendingFocus = false

    /// 快记请求可能早于原生输入框挂到窗口，等挂载后只应用一次。
    func requestFocus() {
        pendingFocus = true
        applyPendingFocus()
    }

    func applyPendingFocus() {
        guard pendingFocus, let view, view.window != nil, view.isEditable else { return }
        pendingFocus = false
        beginEditing()
    }

    /// 点击输入栏时交给 UIKit 管理焦点和原生选区。
    func beginEditing() {
        guard let view, view.window != nil, view.isEditable, !view.isFirstResponder else { return }
        view.becomeFirstResponder()
    }

    /// 保存成功后主动收起键盘。
    func endEditing() {
        view?.resignFirstResponder()
    }

    /// 将尚未确认的输入法候选提交到完整草稿。
    func commitComposition() {
        guard let view else { return }
        if view.markedTextRange != nil { view.unmarkText() }
        (view.delegate as? DockTextEditor.Coordinator)?.commit(view)
    }
}

/// 滚动只改变可见区域，UITextView 始终持有全文。
private final class DockTextView: UITextView {
    var didLayout: (() -> Void)?
    var didAttach: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { didAttach?() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }
}

private struct DockTextEditor: UIViewRepresentable {
    @Binding var text: String
    var handle: DockEditorHandle
    var usesVoiceDraft: Bool
    var fontSize: CGFloat
    var lineHeight: CGFloat
    var viewportHeight: CGFloat
    var placeholder: String
    var onFocus: (Bool) -> Void
    var onLayout: (DockViewport) -> Void
    var identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> DockTextView {
        let view = DockTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.isScrollEnabled = true
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        view.bounces = false
        view.decelerationRate = .fast
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = .zero
        view.textContainer.widthTracksTextView = true
        view.textContainer.heightTracksTextView = false
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.tintColor = UIColor(Cosmos.accent)
        view.keyboardDismissMode = .none
        let coordinator = context.coordinator
        view.didLayout = { [weak view, weak coordinator] in
            if let view { coordinator?.layout(view) }
        }
        view.didAttach = { [weak handle] in
            Task { @MainActor in handle?.applyPendingFocus() }
        }
        handle.view = view
        return view
    }

    func updateUIView(_ view: DockTextView, context: Context) {
        context.coordinator.update(self, view: view)
    }

    /// 正文接受外层提供的宽高，始终给发送按钮保留独立空间。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DockTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        private var parent: DockTextEditor
        private var committedText = ""
        private var displaysVoiceDraft: Bool
        private var applyingUpdate = false
        private var fontHeight: CGFloat = 0
        private var fontSize: CGFloat = 0
        private var contentHeight: CGFloat = 0
        private var pendingViewport = DockViewport()
        private var sentViewport = DockViewport()
        private var pendingReveal = false
        private var revealScheduled = false

        init(_ parent: DockTextEditor) {
            self.parent = parent
            displaysVoiceDraft = parent.usesVoiceDraft
        }

        /// 测量和显示共用原生文本容器与实际字体。
        private var attributes: [NSAttributedString.Key: Any] {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = parent.lineHeight
            style.maximumLineHeight = parent.lineHeight
            style.lineBreakMode = .byWordWrapping
            let font = UIFont(name: CosmosType.regular, size: parent.fontSize) ?? .systemFont(ofSize: parent.fontSize)
            return [.font: font, .paragraphStyle: style, .foregroundColor: UIColor(Cosmos.ink)]
        }

        /// 键入期间保留 UIKit 的选区与组合，语音回调只替换外部新增的全文。
        func update(_ parent: DockTextEditor, view: DockTextView) {
            self.parent = parent
            view.isAccessibilityElement = true
            view.accessibilityLabel = parent.usesVoiceDraft ? "正在转写" : "念头文字"
            view.accessibilityHint = parent.usesVoiceDraft ? nil : parent.placeholder
            view.accessibilityIdentifier = parent.identifier
            if view.markedTextRange == nil {
                let sourceChanged = displaysVoiceDraft != parent.usesVoiceDraft
                let canReplace = !view.isFirstResponder || sourceChanged || parent.usesVoiceDraft
                let fontChanged = fontSize != parent.fontSize || fontHeight != parent.lineHeight
                if canReplace && parent.text != committedText {
                    setDocument(parent.text, in: view)
                } else if fontChanged {
                    let style = attributes
                    view.textStorage.addAttributes(style, range: NSRange(location: 0, length: view.textStorage.length))
                    view.typingAttributes = style
                }
                fontSize = parent.fontSize
                fontHeight = parent.lineHeight
                displaysVoiceDraft = parent.usesVoiceDraft
            }
            layout(view)
        }

        /// App 内麦克风追加到草稿末尾，即使键盘收起，也让最新一行进入可视区。
        private func setDocument(_ document: String, in view: DockTextView) {
            let style = attributes
            committedText = document
            applyingUpdate = true
            view.attributedText = NSAttributedString(string: document, attributes: style)
            view.typingAttributes = style
            view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
            applyingUpdate = false
            pendingReveal = true
        }

        /// 输入法候选确认后才写回全文。普通布局刷新不回写旧文本。
        func commit(_ view: DockTextView) {
            guard !applyingUpdate, !parent.usesVoiceDraft, view.markedTextRange == nil else { return }
            let current = view.text ?? ""
            guard current != committedText else { return }
            committedText = current
            if current != parent.text { parent.text = current }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !applyingUpdate, let view = textView as? DockTextView else { return }
            commit(view)
            pendingReveal = true
            layout(view)
        }

        /// 候选成词有时只触发选区回调，待 UIKit 结束组合再同步。
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !applyingUpdate, let view = textView as? DockTextView else { return }
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.commit(view)
            }
        }

        func textViewShouldBeginEditing(_ textView: UITextView) -> Bool { !parent.usesVoiceDraft }

        /// App 麦克风收音时保留现有键盘，转写结束立即恢复键入。
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !parent.usesVoiceDraft
        }

        func textViewDidBeginEditing(_ textView: UITextView) { reportFocus(true, from: textView) }

        func textViewDidEndEditing(_ textView: UITextView) {
            if let view = textView as? DockTextView { commit(view) }
            reportFocus(false, from: textView)
        }

        /// SwiftUI 仅接收 UIKit 已确认的焦点状态。
        private func reportFocus(_ focused: Bool, from textView: UITextView) {
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let textView, textView.isFirstResponder == focused else { return }
                self?.parent.onFocus(focused)
            }
        }

        /// 文本容器高度不限，末尾换行产生的空行也参与扩展和滚动。
        func layout(_ view: DockTextView) {
            guard !applyingUpdate, view.bounds.width > 1 else { return }
            let manager = view.layoutManager
            let container = view.textContainer
            manager.ensureLayout(for: container)
            contentHeight = max(parent.lineHeight, manager.usedRect(for: container).maxY,
                                manager.extraLineFragmentRect.maxY)
            publishViewport(view)
            scheduleReveal(in: view)
        }

        /// 手动滚动只报告位置和页码，全文、光标和键盘均继续由 UIKit 管理。
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !applyingUpdate, let view = scrollView as? DockTextView else { return }
            publishViewport(view)
        }

        /// 等 SwiftUI 和 UIKit 完成测量后，只在有新输入时将插入点移进可视区。
        private func scheduleReveal(in view: DockTextView) {
            guard pendingReveal, !revealScheduled else { return }
            revealScheduled = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.revealScheduled = false
                guard self.pendingReveal, abs(view.bounds.height - self.parent.viewportHeight) < 1 else { return }
                self.pendingReveal = false
                view.layoutIfNeeded()
                guard let selection = view.selectedTextRange else { return }
                let caret = view.caretRect(for: selection.end)
                let current = max(0, view.contentOffset.y)
                let height = view.bounds.height
                let maximum = max(0, self.contentHeight - height)
                let target = min(maximum, max(0, max(caret.maxY - height, min(current, caret.minY))))
                guard abs(target - current) > 0.5 else { return }
                view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            }
        }

        /// 只发布显示状态。组合文本允许刷新高度，但仍由 commit 决定何时写草稿。
        private func publishViewport(_ view: DockTextView) {
            let value = view.text ?? ""
            let state = DockViewport(contentHeight: contentHeight, offset: max(0, view.contentOffset.y).rounded(),
                                     hasText: value.contains { !$0.isWhitespace }, containsCharacters: !value.isEmpty)
            guard state != pendingViewport else { return }
            pendingViewport = state
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingViewport != self.sentViewport else { return }
                self.sentViewport = self.pendingViewport
                self.parent.onLayout(self.sentViewport)
            }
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
