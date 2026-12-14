import SwiftUI
import UIKit

struct IdeaEditSheet: View {
    let idea: IdeaRecord
    let projects: [ProjectRecord]
    let schedule: () -> Void
    var onSave: (IdeaRecord, String, UUID?) throws -> Void
    var onClose: () -> Void

    @State private var capture: VoiceCaptureState
    @State private var editor = IdeaEditorHandle()
    @State private var restoredBase: IdeaRecord?
    @State private var restored = false
    @State private var draftReadable = true
    @State private var closed = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var selected: UUID?
    @State private var confirmClosing = false
    @State private var feedback: String?
    @State private var showingProjects = false
    @State private var copiedText: String?
    @State private var composing = false
    @State private var compositionRevision = 0
    @State private var operationsHeight: CGFloat = 0
    @State private var detent = PresentationDetent.height(582)
    @ScaledMetric(relativeTo: .body) private var projectRowHeight: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(idea: IdeaRecord, projects: [ProjectRecord], schedule: @escaping () -> Void, onSave: @escaping (IdeaRecord, String, UUID?) throws -> Void,
         onClose: @escaping () -> Void) {
        self.idea = idea
        self.projects = projects
        self.schedule = schedule
        self.onSave = onSave
        self.onClose = onClose
        _capture = State(initialValue: VoiceCaptureState(projectID: idea.projectID, service: makeSpeechCaptureService(),
                                                        file: nil, initialText: idea.text))
        _selected = State(initialValue: idea.projectID)
    }

    private var text: String { capture.draft.text }
    private var dirty: Bool { idea.text != text || idea.projectID != selected }
    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("这个念头").font(CosmosType.font(22, medium: true))
                        .onTapGesture { editor.view?.resignFirstResponder() }
                        .accessibilityIdentifier("idea-editor-title")
                    Spacer()
                    Button(idea.entryKind == .todo ? "改期" : "转为待办", action: schedule)
                        .font(.footnote).frame(minWidth: 44, minHeight: 44)
                        .disabled(dirty || capture.isCapturing)
                        .accessibilityHint("有改动时请先保存正文")
                        .accessibilityIdentifier("idea-to-todo")
                    SavePill(title: "完成", disabled: blank || capture.isCapturing, action: save)
                }
                Text(idea.createdAt.formatted(date: .abbreviated, time: .omitted) + " · " +
                     (idea.source == .speech ? "语音记录" : "文字记录"))
                    .font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
            }
            GeometryReader { available in
                // GeometryReader 位于页头和麦克风之间，键盘变化后重新分配剩余空间。
                let height = max(0, available.size.height - 8)
                let controls = min(operationsHeight, max(0, height - 52))
                let maximum = max(0, height - controls)
                let projectRows = available.size.height >= 290 ? 2 : 1
                VStack(alignment: .leading, spacing: 8) {
                    IdeaBodyEditor(capture: capture, handle: editor, draftText: text,
                                   maxHeight: maximum, compositionRevision: compositionRevision,
                                   onComposition: { marked in
                        composing = marked
                        if marked { compositionRevision &+= 1 }
                    }, onFocus: {
                        if detent != .large { detent = .large }
                    }, onOverflow: {
                        if detent != .large { detent = .large }
                    })
                    .frame(width: available.size.width)
                    .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 20))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    ScrollView {
                        editorOperations(projectRows: projectRows)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { operationsHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: controls)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: text)
            }
        }
        .foregroundStyle(Cosmos.ink)
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .safeAreaInset(edge: .bottom, spacing: 0) { voiceFooter }
        .presentationDetents([.height(582), .large], selection: $detent)
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
        .modifier(VoiceCaptureLifecycle(capture: capture))
        .onAppear { restoreEdit() }
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(280))
            if !Task.isCancelled { persistEdit() }
        }
        .onChange(of: selected) { _, _ in persistEdit() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { persistEdit() } }
        .onDisappear { persistEdit(); capture.leave() }
        .interactiveDismissDisabled(dirty || composing || capture.isCapturing)
        .confirmationDialog("保存这个念头的修改？", isPresented: $confirmClosing, titleVisibility: .visible) {
            if !blank && !capture.isCapturing { Button("保存修改", action: save) }
            Button("放弃修改", role: .destructive) {
                do {
                    if draftReadable { try ThoughtBoardApp.editorDrafts.remove(idea.id) }
                    closed = true
                    onClose()
                } catch { feedback = "草稿未能清除，请重试。" }
            }
            Button("继续编辑", role: .cancel) {}
        }
    }

    /// 归属、复制及关闭保留在输入框下方，展开更多项目时在有限区域内滚动。
    private func editorOperations(projectRows: Int) -> some View {
        let pickerHeight = projects.count > 4 && projectRows == 2 ? projectRowHeight * 2 + 7 : projectRowHeight
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("放进一个项目").font(CosmosType.font(13)).foregroundStyle(Cosmos.secondary)
                Spacer()
                if projects.count > 4 {
                    Button(showingProjects ? "收起项目" : "更多项目") { showingProjects.toggle() }
                        .font(CosmosType.font(13))
                        .frame(minHeight: 44)
                }
            }
            if !projects.isEmpty {
                Group {
                    if showingProjects {
                        ScrollView {
                            ProjectChipFlow { ForEach(projects, content: projectChip) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(spacing: 7) { ForEach(projects, content: projectChip) }
                                .frame(height: pickerHeight, alignment: .topLeading)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
                .frame(height: pickerHeight, alignment: .topLeading)
                .accessibilityIdentifier("idea-project-viewport")
            }
            Text(selectionLabel).font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                .accessibilityValue(selectionLabel)
            if let feedback { Text(feedback).font(CosmosType.font(13)).foregroundStyle(Cosmos.danger) }
            if blank { Text("写一点内容再保存").font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary) }
            HStack {
                Button {
                    UIPasteboard.general.string = text
                    copiedText = text
                } label: {
                    let copied = copiedText == text
                    Label(copied ? "已复制念头" : "复制念头", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(CosmosType.font(14)).foregroundStyle(Cosmos.accessibleInk).frame(minHeight: 44)
                }
                .buttonStyle(.plain).disabled(blank)
                .accessibilityIdentifier("copy-idea")
                Spacer()
                if dirty || composing || capture.isCapturing {
                    Button("关闭编辑", action: requestClose).font(CosmosType.font(13))
                        .frame(minHeight: 44)
                }
            }
        }
    }

    /// 键盘和底部指示条之上居中放置麦克风，正文由外层滚动区避让。
    private var voiceFooter: some View {
        VStack(spacing: 5) {
            if let status = capture.inlineStatus {
                Text(status).font(CosmosType.font(12)).foregroundStyle(Cosmos.accessibleInk)
                    .accessibilityIdentifier("voice-status")
            }
            InlineVoiceButton(capture: capture, size: 72, identifier: "idea-edit-voice", onPress: press)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Cosmos.surface)
    }

    /// 关闭时先收尾录音并保留已收到的文字，再检查是否需要放弃确认。
    private func requestClose() {
        capture.interrupted()
        editor.commitComposition(to: capture)
        editor.view?.resignFirstResponder()
        if dirty { confirmClosing = true }
        else { onClose() }
    }

    private var selectionLabel: String {
        let name = projects.first { $0.id == selected }?.name
        return name.map { "将归入「\($0)」" } ?? "未归类"
    }

    /// 再点已选项目时取消归类，状态随正文一同在点完成后提交。
    private func projectChip(_ project: ProjectRecord) -> some View {
        let chosen = selected == project.id
        return Button {
            selected = chosen ? nil : project.id
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 8, height: 8)
                Text(project.name).font(CosmosType.font(13)).lineLimit(1)
                if chosen { Image(systemName: "checkmark").font(.system(size: 10)) }
            }
            .foregroundStyle(Cosmos.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: projectRowHeight)
            .background(Cosmos.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(chosen ? Cosmos.ink : Cosmos.line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("idea-project-option")
    }

    /// 从旧稿恢复时保留打开时的底稿，另一端改动后不能直接覆盖。
    private func restoreEdit() {
        guard !restored else { return }
        defer { restored = true }
        do {
            guard let saved = try ThoughtBoardApp.editorDrafts.load(idea.id) else { return }
            if saved.text == idea.text && saved.projectID == idea.projectID {
                try ThoughtBoardApp.editorDrafts.remove(idea.id)
                return
            }
            restoredBase = saved.original
            capture.updateText(saved.text)
            selected = saved.projectID
            feedback = "已恢复上次未保存的修改。"
        } catch {
            draftReadable = false
            feedback = "暂时读不到草稿，原文件已保留。"
        }
    }

    private func persistEdit() {
        guard restored, draftReadable, !closed else { return }
        do {
            if dirty {
                try ThoughtBoardApp.editorDrafts.save(LocalEdit(id: idea.id, original: restoredBase ?? idea,
                        text: text, title: nil, projectID: selected))
            } else { try ThoughtBoardApp.editorDrafts.remove(idea.id) }
        } catch { feedback = "草稿写入失败，修改暂时只保留在本页。" }
    }

    /// 只在你点完成后提交正文和归属。
    private func save() {
        guard !capture.isCapturing else { return }
        editor.commitComposition(to: capture)
        guard !blank else { return }
        do {
            try onSave(restoredBase ?? idea, text, selected)
            closed = true
            if draftReadable { try? ThoughtBoardApp.editorDrafts.remove(idea.id) }
        } catch { feedback = error.localizedDescription }
    }
    private func press(_ event: VoicePressEvent) {
        var selection: NSRange?
        if event == .began || (event == .accessibilityActivate && !capture.accessibilityRecording) {
            editor.commitComposition(to: capture)
            selection = editor.view?.selectedRange
        }
        capture.press(event, selection: selection)
    }
}

/// 使用胶囊的原始宽度排版，当前行放不下时从下一行左端继续。
private struct ProjectChipFlow: Layout {
    private let spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .greatestFiniteMagnitude
        let frames = frames(for: subviews, width: width)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0,
                      height: frames.last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}

@MainActor
private final class IdeaEditorHandle {
    weak var view: UITextView?

    func commitComposition(to capture: VoiceCaptureState) {
        guard let view else { return }
        if view.markedTextRange != nil { view.unmarkText() }
        capture.updateText(view.text)
    }
}

private struct IdeaBodyEditor: UIViewRepresentable {
    let capture: VoiceCaptureState
    let handle: IdeaEditorHandle
    let draftText: String
    let maxHeight: CGFloat
    let compositionRevision: Int
    let onComposition: (Bool) -> Void
    let onFocus: () -> Void
    let onOverflow: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(capture: capture, onComposition: onComposition, onFocus: onFocus)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.alwaysBounceVertical = false
        view.keyboardDismissMode = .interactive
        view.showsHorizontalScrollIndicator = false
        view.textColor = UIColor(Cosmos.ink)
        view.tintColor = UIColor(Cosmos.ink)
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = "念头原文"
        view.accessibilityIdentifier = "idea-editor"
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        let font = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: UIFont(name: CosmosType.regular, size: 18) ?? .systemFont(ofSize: 18))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: UIColor(Cosmos.ink), .paragraphStyle: style
        ]
        view.attributedText = NSAttributedString(string: capture.draft.text, attributes: attributes)
        view.typingAttributes = attributes
        view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
        view.delegate = context.coordinator
        handle.view = view
        return view
    }

    /// 用原生排版测量全文，保留键盘组合中的字形，超过可用高度后使用原生内滚动。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let measured = ceil(uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        if measured > maxHeight + 2, maxHeight > 0 {
            DispatchQueue.main.async(execute: onOverflow)
        }
        return CGSize(width: width, height: min(max(52, measured), maxHeight))
    }

    func updateUIView(_ view: UITextView, context: Context) {
        _ = compositionRevision // 未提交的组合输入也会触发重新测高。
        guard view.markedTextRange == nil, view.text != draftText else { return }
        let attributes = view.typingAttributes
        let selection = view.selectedRange
        let text = draftText
        view.attributedText = NSAttributedString(string: text, attributes: attributes)
        view.typingAttributes = attributes
        let length = text.utf16.count
        let location = min(capture.dictatedCaret ?? selection.location, length)
        view.selectedRange = NSRange(location: location,
                                     length: capture.dictatedCaret == nil ? min(selection.length, length - location) : 0)
        view.scrollRangeToVisible(view.selectedRange)
        if capture.dictatedCaret != nil {
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.scrollRangeToVisible(view.selectedRange)
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let capture: VoiceCaptureState
        let onComposition: (Bool) -> Void
        let onFocus: () -> Void

        init(capture: VoiceCaptureState, onComposition: @escaping (Bool) -> Void, onFocus: @escaping () -> Void) {
            self.capture = capture
            self.onComposition = onComposition
            self.onFocus = onFocus
        }

        func textViewShouldBeginEditing(_ textView: UITextView) -> Bool { !capture.isCapturing }

        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async(execute: onFocus)
        }

        /// 当前原生输入焦点保持，转写期间临时保护原选区。
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !capture.isCapturing
        }

        func textViewDidChange(_ textView: UITextView) {
            let composing = textView.markedTextRange != nil
            onComposition(composing)
            if !composing { capture.updateText(textView.text) }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            onComposition(false)
        }
    }
}

struct ProjectEditSheet: View {
    let project: ProjectRecord?
    let existingNames: [String]
    let deletion: ProjectDeletion?
    var onSave: (String, String) throws -> Void
    var onClose: () -> Void
    var onDelete: (ProjectDeletion) throws -> Void
    @State private var name: String
    @Environment(BoardAppearance.self) private var appearance
    @State private var colors: [String] = []
    @State private var selectedColor: String
    @State private var confirmClosing = false
    @State private var pendingDeletion: ProjectDeletion?
    @State private var feedback: String?
    @FocusState private var focusName: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(project: ProjectRecord?, existingNames: [String], deletion: ProjectDeletion?,
         onSave: @escaping (String, String) throws -> Void, onClose: @escaping () -> Void,
         onDelete: @escaping (ProjectDeletion) throws -> Void) {
        self.project = project
        self.existingNames = existingNames
        self.deletion = deletion
        self.onSave = onSave
        self.onClose = onClose
        self.onDelete = onDelete
        _name = State(initialValue: project?.name ?? "")
        _selectedColor = State(initialValue: project?.colorToken ?? "clay")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var dirty: Bool { name != (project?.name ?? "") || selectedColor != (colors.first ?? selectedColor) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button("取消") {
                        if dirty { confirmClosing = true } else { onClose() }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("project-edit-cancel")
                    Spacer()
                    if let deletion { removalButton(for: deletion) }
                }
                .overlay {
                    Text(project == nil ? "新建项目" : "编辑项目").font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 74)
                        .allowsHitTesting(false)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 8) {
                    Text("项目名称").font(CosmosType.font(13)).foregroundStyle(Cosmos.secondary)
                    TextField("写个项目名称", text: $name)
                        .font(CosmosType.font(17)).padding(.horizontal, 15).frame(minHeight: 54)
                        .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 16))
                        .focused($focusName)
                        .accessibilityLabel("项目名称")
                        .accessibilityIdentifier("project-name")
                    if !trimmed.isEmpty && existingNames.contains(trimmed) {
                        Text("已有同名项目，可以换个名字便于区分。")
                            .font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("项目颜色")
                        Spacer()
                        Text(colorName(selectedColor))
                    }.font(.subheadline).foregroundStyle(Cosmos.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(colors, id: \.self, content: swatch)
                        }.padding(.horizontal, 3)
                    }
                    .accessibilityIdentifier("project-colors")
                    .onAppear {
                        guard colors.isEmpty else { return }
                        colors = appearance.projectPalette.next(current: project?.colorToken)
                        selectedColor = colors.first ?? selectedColor
                    }
                }
                if let feedback { Text(feedback).font(CosmosType.font(13)).foregroundStyle(Cosmos.danger) }
                SavePill(title: project == nil ? "保存项目" : "保存修改", disabled: trimmed.isEmpty,
                         expands: true, action: save)
                .accessibilityIdentifier("save-project")
            }
            .foregroundStyle(Cosmos.ink)
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.height(390), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
        .interactiveDismissDisabled(dirty)
        .projectDeletionAlert($pendingDeletion) { request in
            do { try onDelete(request) } catch { feedback = error.localizedDescription }
        }
        .confirmationDialog("保存项目修改？", isPresented: $confirmClosing, titleVisibility: .visible) {
            if !trimmed.isEmpty { Button("保存修改", action: save) }
            Button("放弃修改", role: .destructive, action: onClose)
            Button("继续编辑", role: .cancel) {}
        }
    }

    /// 只有编辑已有项目时才显示删除入口。
    private func removalButton(for request: ProjectDeletion) -> some View {
        Button {
            focusName = false
            pendingDeletion = request
        } label: {
            Text("删除项目").font(CosmosType.font(14))
                .foregroundStyle(Cosmos.danger).frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("delete-project")
    }

    private func colorName(_ token: String) -> String {
        if token == "sand" { return "沙色" }
        return ProjectPalette.swatches.first { $0.token == token }?.label ?? "原色"
    }

    private func swatch(_ token: String) -> some View {
        let chosen = token == selectedColor
        return Button { selectedColor = token } label: {
            Circle().fill(Cosmos.planet(token, increased: contrast == .increased))
                .frame(width: 30, height: 30)
                .overlay {
                    if chosen {
                        Circle().stroke(Cosmos.ink, lineWidth: 2).padding(-4)
                    }
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(colorName(token)).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        if trimmed.count > 12 && trimmed != project?.name {
            feedback = "名字再短一点，建议 12 个字以内。"
            return
        }
        do { try onSave(trimmed, selectedColor) } catch { feedback = error.localizedDescription }
    }
}

enum LocalMenuAction {
    case close, openProject(UUID), editProject(UUID), newProject, trash, settings, export, about, sync, authorizeVoice
}

/// 未归类念头可以逐条恢复。项目内删除的念头仍在所属项目中管理。
struct ProjectTrash: View {
    @State private var expanded: Set<UUID> = []
    @State private var reading: IdeaRecord?
    let repository: BoardRepository
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(BoardAppearance.self) private var appearance
    @State private var hint = ""
    @State private var reveal: ProjectSwipeReveal?
    @State private var confirmation: Removal?
    @State private var feedback: String?

    private enum Removal {
        case project(ProjectRecord), all

        var title: String {
            switch self {
            case .project: "彻底删除项目？"
            case .all: "清空回收站？"
            }
        }

        var message: String {
            switch self {
            case .project(let project): "将永久删除「\(project.name)」及其中所有念头，且无法恢复。"
            case .all: "将永久删除回收站内的全部项目及其念头，且无法恢复。"
            }
        }

        var button: String {
            switch self {
            case .project: "彻底删除"
            case .all: "清空回收站"
            }
        }
    }

    var body: some View {
        let projects = repository.deletedProjects
        let ideas = repository.deletedIdeas(in: nil)
        let counts = Dictionary(grouping: repository.ideas, by: \.projectID)
        VStack(spacing: 0) {
            header(hasProjects: !projects.isEmpty, hasIdeas: !ideas.isEmpty)
            Text(hint).font(.subheadline).foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.bottom, 14)
                .task { hint = appearance.phrase(.trash) }
            if projects.isEmpty && ideas.isEmpty {
                Text("回收站是空的")
                    .font(CosmosType.font(15))
                    .foregroundStyle(Cosmos.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("trash-empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(projects) { project in
                            projectRow(project, count: counts[project.id]?.count ?? 0)
                            if expanded.contains(project.id) {
                                let items = repository.activeIdeas(in: project.id) + repository.deletedIdeas(in: project.id)
                                ForEach(items) { item in
                                    Button { reading = item } label: {
                                        HStack {
                                            Text((item.deletedAt == nil ? "" : "［已删除］") + item.listTitle)
                                                .lineLimit(2).multilineTextAlignment(.leading)
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                        .font(.subheadline).foregroundStyle(Cosmos.ink)
                                        .padding(.horizontal, 12).frame(minHeight: 48)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                                    }
                                    .padding(.leading, 22).buttonStyle(.plain)
                                    .accessibilityIdentifier("trash-preview")
                                }
                            }
                        }
                        ForEach(ideas) { idea in
                            ideaRow(idea)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .contentMargins(.horizontal, 22, for: .scrollContent)
                .accessibilityIdentifier("trash-project-list")
            }
            if let feedback { QuietNotice(text: feedback) }
        }
        .background(appearance.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $reading) { item in
            NavigationStack {
                ScrollView {
                    Text(item.fullText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22).accessibilityIdentifier("trash-readonly")
                }
                .background(appearance.background)
                .navigationTitle("查看内容").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { reading = nil }.accessibilityIdentifier("trash-preview-close") }
            }
        }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { removal in
            Button(removal.button, role: .destructive) {
                apply {
                    switch removal {
                    case .project(let project): try repository.permanentlyDeleteProject(project.id)
                    case .all: try repository.emptyProjectTrash()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { removal in
            Text(removal.message)
        }
    }

    /// 保留原有的逐项恢复和清空确认，只处理已删除的项目。
    private func header(hasProjects: Bool, hasIdeas: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RoundControl(icon: "chevron.left", label: "返回") { dismiss() }
                    .accessibilityIdentifier("trash-back")
                Spacer()
                if hasProjects {
                    Menu {
                        Button(hasIdeas ? "清空已删除项目" : "清空回收站", role: .destructive) {
                            reveal = nil
                            confirmation = .all
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 19, weight: .medium))
                            .foregroundStyle(Cosmos.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("回收站操作")
                    .background(.white, in: Circle())
                    .accessibilityIdentifier("trash-actions")
                }
            }
            Text("回收站")
                .font(.largeTitle.bold()).foregroundStyle(Cosmos.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(hasIdeas ? "回收站" : "项目回收站")
                .accessibilityIdentifier("trash-title")
        }
        .padding(.top, 6)
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
    }

    /// 即使五秒撤销窗口已经过去，也可以找回未归类念头。本行不提供永久删除。
    private func ideaRow(_ idea: IdeaRecord) -> some View {
        let date = idea.deletedAt?.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))) ?? ""
        return HStack(spacing: 12) {
            Image(systemName: "bubble.left")
                .frame(width: 32, height: 32)
                .background(Cosmos.color(appearance.palette.colors.tints[1]), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.text).font(.subheadline.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Text("\(date)删除 · 念头").font(.caption).foregroundStyle(Cosmos.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                reveal = nil
                apply { try repository.restoreIdea(idea.id) }
            } label: {
                restoreLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel("恢复念头\(idea.text)")
            .accessibilityIdentifier("trash-restore-idea")
        }
        .foregroundStyle(Cosmos.ink)
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
    }

    private var restoreLabel: some View {
        Text("恢复").font(.footnote)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Cosmos.color(ThemeTokens.Color.selectedCard), in: Capsule())
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    /// 摘要包括项目内的全部念头，侧滑时先收起操作，普通点击展开只读列表。
    private func projectRow(_ project: ProjectRecord, count: Int) -> some View {
        let date = project.deletedAt?.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))) ?? ""
        let detail = "\(count) 个念头 · 删除于 \(date)"
        return ProjectSwipeRow(
            id: project.id, reveal: $reveal,
            rightSwipe: .init(title: "恢复", identifier: "trash-restore", width: 54,
                              ink: Cosmos.color(0x5F6E62), tracking: 0,
                              action: { apply { try repository.restoreProject(project.id) } }),
            leftSwipe: .init(title: "彻底删除", identifier: "trash-purge", width: 68,
                             ink: Cosmos.danger, fontSize: 12, tracking: 0,
                             action: { confirmation = .project(project) }),
            animatesReveal: false
        ) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "folder")
                        .frame(width: 32, height: 32)
                        .background(Cosmos.color(appearance.palette.colors.tints[0]), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name).font(.subheadline.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        Text(detail).font(.caption).foregroundStyle(Cosmos.secondary)
                    }
                    if count > 0 {
                        Image(systemName: expanded.contains(project.id) ? "chevron.down" : "chevron.right")
                            .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    if reveal != nil { reveal = nil; return }
                    guard count > 0 else { return }
                    if !expanded.insert(project.id).inserted { expanded.remove(project.id) }
                }
                .accessibilityAddTraits(count > 0 ? .isButton : [])
                .accessibilityHint(count == 0 ? "" : expanded.contains(project.id) ? "收起内容" : "展开内容")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(project.name)
                .accessibilityValue(detail)
                .accessibilityIdentifier("trash-project-row")
                .accessibilityAction(named: "显示恢复") { reveal = .init(rowID: project.id, direction: .right) }
                .accessibilityAction(named: "显示彻底删除") { reveal = .init(rowID: project.id, direction: .left) }
                Button {
                    reveal = nil
                    apply { try repository.restoreProject(project.id) }
                } label: {
                    restoreLabel
                }
                .buttonStyle(.plain)
                .accessibilityLabel("恢复项目\(project.name)")
                .accessibilityIdentifier("trash-restore-direct")
            }
            .foregroundStyle(Cosmos.ink)
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
        }
    }

    /// 仓库保存失败时保留原列表，在当前页面显示错误。
    private func apply(_ operation: () throws -> Void) {
        feedback = nil
        do { try operation() }
        catch { feedback = error.localizedDescription }
    }
}

/// 首页行的归类动作只提交选中的项目，关闭选择时仍保持原归属。
struct IdeaProjectPicker: View {
    let projects: [ProjectRecord]
    let onClose: () -> Void
    let onSelect: (ProjectRecord) throws -> Void
    @State private var feedback: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("归类到项目").font(CosmosType.font(22, medium: true))
                    Spacer()
                    RoundControl(icon: "xmark", label: "关闭", action: onClose)
                }
                if projects.isEmpty {
                    Text("还没有项目。").foregroundStyle(Cosmos.secondary)
                }
                ForEach(projects) { project in
                    Button {
                        do { try onSelect(project) } catch { feedback = error.localizedDescription }
                    } label: {
                        HStack(spacing: 10) {
                            Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 12, height: 12)
                            Text(project.name)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("classify-project")
                }
                if let feedback { Text(feedback).foregroundStyle(Cosmos.danger) }
            }
            .padding(22)
        }
        .buttonStyle(.plain)
        .font(CosmosType.font(15))
        .foregroundStyle(Cosmos.ink)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
    }
}

struct AboutSheet: View {
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("小念头").font(CosmosType.font(22, medium: true))
                    Spacer()
                    RoundControl(icon: "xmark", label: "关闭", action: onClose)
                }
                Text("版本 " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                    .foregroundStyle(Cosmos.secondary)
                Text("记录想法，慢慢归拢。")
                Text("念头保存在本机，语音在支持本机转写时启用。系统备份由你的 iPhone 设置控制。")
                Text("可通过「本机数据导出」存一份完整文字记录。")
                if let license = Bundle.main.url(forResource: "Noto-SIL-License", withExtension: "txt"),
                   let text = try? String(contentsOf: license, encoding: .utf8) {
                    DisclosureGroup("Noto Sans CJK SC 字体许可") {
                        Text(text).font(.footnote).textSelection(.enabled)
                    }
                }
            }
            .font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
            .padding(22)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
    }
}

struct SavePill: View {
    let title: String
    var disabled = false
    var expands = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(CosmosType.font(14, medium: true))
                .foregroundStyle(Cosmos.surface)
                .padding(.horizontal, 17)
                .frame(maxWidth: expands ? .infinity : nil, minHeight: expands ? 54 : 44)
                .background(Cosmos.ink, in: Capsule())
                .opacity(disabled ? 0.50 : 1)
        }.buttonStyle(.plain).disabled(disabled)
    }
}


extension View {
    /// 确认时展示实际项目名称和关联条数，取消只关闭弹窗。
    func projectDeletionAlert(_ request: Binding<ProjectDeletion?>, onConfirm: @escaping (ProjectDeletion) -> Void) -> some View {
        alert("删除「\(request.wrappedValue?.project.name ?? "")」？", isPresented: Binding(
            get: { request.wrappedValue != nil },
            set: { if !$0 { request.wrappedValue = nil } }
        ), presenting: request.wrappedValue) { item in
            Button("移入回收站", role: .destructive) { onConfirm(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text(item.containsIdeas
                 ? "项目里的 \(item.ideaCount) 条念头也会一起移入回收站。你可以在回收站恢复整个项目。"
                 : "这是一个空项目。移入回收站后仍可恢复。")
        }
    }
}
