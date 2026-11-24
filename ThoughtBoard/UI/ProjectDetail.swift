import SwiftUI
import UIKit

struct ProjectDetail: View {
    private enum RowIdentity: Hashable {
        case active(UUID)
        case deleted(UUID)
    }

    let project: ProjectRecord
    let repository: BoardRepository
    @Binding var draft: String
    let onWrite: () -> Void
    let onSpeak: (VoicePressEvent) -> Void
    let onEditIdea: (UUID) -> Void
    let onEditProject: () -> Void
    let onMoveToCanvas: (IdeaRecord) -> Void
    let onNotice: (String) -> Void
    let notice: Notice?
    var voice: VoiceCaptureState? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsDeleted = false
    @State private var purging: IdeaRecord?
    @State private var swipeReveal: ProjectSwipeReveal?
    @State private var showsCopyOptions = false
    @State private var pendingCopyCount: Int?
    @State private var copyToast: CopyToast?
    @State private var dockAvailableHeight: CGFloat?
    @State private var batchSelection: Set<UUID>? = Self.initialBatchSelection
    @ScaledMetric(relativeTo: .body) private var indexWidth: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var extraDigitWidth: CGFloat = 8

    private struct CopyToast: Identifiable {
        let id = UUID()
        let text: String
    }

    /// 模拟器可验证定稿的批量态。正式入口等页头方案定稿后接入。
    private static var initialBatchSelection: Set<UUID>? {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if environment["THOUGHT_BOARD_UI_TEST_STORE"] != nil,
           environment["THOUGHT_BOARD_UI_TEST_BATCH"] == "1" { return [] }
        #endif
        return nil
    }

    var body: some View {
        let active = repository.activeIdeas(in: project.id)
        let deleted = repository.deletedIdeas(in: project.id)
        let numberColumn = indexWidth + CGFloat(max(0, String(active.count + deleted.count).count - 2)) * extraDigitWidth

        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header(activeCount: active.count)
                    ForEach(Array(active.enumerated()), id: \.element.id) { index, idea in
                        Group {
                            if let batchSelection {
                                batchRow(idea, index: index + 1, numberColumn: numberColumn,
                                         selected: batchSelection.contains(idea.id))
                            } else {
                                activeRow(idea, index: index + 1, numberColumn: numberColumn)
                            }
                        }
                        .id(RowIdentity.active(idea.id))
                    }
                    if active.isEmpty {
                        Text(deleted.isEmpty ? "这里还很安静。把相关的念头放进来。" : "暂时没有正在保留的念头。")
                            .font(CosmosType.font(14)).foregroundStyle(secondary)
                            .padding(.vertical, 18)
                    }
                    if !deleted.isEmpty {
                        deletedToggle(count: deleted.count)
                        if showsDeleted {
                            ForEach(Array(deleted.enumerated()), id: \.element.id) { index, idea in
                                deletedRow(idea, index: active.count + index + 1, numberColumn: numberColumn)
                                    .id(RowIdentity.deleted(idea.id))
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 15)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            if let notice {
                QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
            }
            if let batchSelection {
                batchBar(active: active, selection: batchSelection)
            } else {
                InputDock(placeholder: "为\(project.name)添个念头…", text: $draft,
                          onFocus: { _ in }, onSend: onWrite, onSpeak: onSpeak,
                          maximumHeight: dockAvailableHeight, voice: voice)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockAvailableHeight = $0 }
        .overlay(alignment: .top, content: copyToastOverlay)
        .background(Cosmos.canvas.ignoresSafeArea())
        .navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Cosmos.canvas, for: .navigationBar)
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { backButton }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { trailingButton }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { backButton }
                ToolbarItem(placement: .topBarTrailing) { trailingButton }
            }
        }
        .onChange(of: deleted.count) { previous, current in
            // 删除后回到收起态；恢复最后一条也结束本次展开。
            if current > previous || current == 0 { showsDeleted = false }
        }
        .sheet(isPresented: $showsCopyOptions, onDismiss: showCopyToast) {
            copyOptions(activeCount: active.count, deletedCount: deleted.count)
        }
        .task(id: copyToast?.id) {
            guard let id = copyToast?.id else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, copyToast?.id == id else { return }
            copyToast = nil
        }
        .alert("彻底删除这个念头？", isPresented: Binding(
            get: { purging != nil }, set: { if !$0 { purging = nil } }
        ), presenting: purging) { idea in
            Button("彻底删除", role: .destructive) { apply { try repository.permanentlyDeleteIdea(idea.id) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("删除后无法恢复。") }
    }

    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }
    private var deletedNumber: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.deletedNumber }

    private var backButton: some View {
        RoundControl(icon: "chevron.left", label: "返回") { dismiss() }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if batchSelection != nil {
            Button { batchSelection = nil } label: {
                Text("取消").font(CosmosType.font(15)).foregroundStyle(secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("project-batch-cancel")
        } else {
            copyButton
        }
    }

    /// 只在有效卡片显示勾选圆，保留相同的编号、文字和时间排版。
    private func batchRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat, selected: Bool) -> some View {
        let number = String(format: "%02d", index)
        return Button {
            guard var batchSelection else { return }
            if selected { batchSelection.remove(idea.id) } else { batchSelection.insert(idea.id) }
            self.batchSelection = batchSelection
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? Cosmos.accessibleAccent : Cosmos.accessibleInk)
                    .accessibilityHidden(true)
                ideaPreview(idea, number: number, numberColumn: numberColumn)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(selected ? Cosmos.color(0xF4EBE4) : Cosmos.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .strokeBorder(selected ? Cosmos.accent.opacity(0.42) : Cosmos.ink.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第\(number)条，\(idea.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 全选和提交同时以项目当前有效项为准。保存失败时保留多选状态。
    private func batchBar(active: [IdeaRecord], selection: Set<UUID>) -> some View {
        let available = Set(active.map(\.id))
        let selected = selection.intersection(available)
        return HStack(spacing: 14) {
            Text("已选 \(selected.count)").font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
            Button { batchSelection = available } label: {
                Text("全选").font(CosmosType.font(15)).foregroundStyle(Cosmos.accessibleAccent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(available.isEmpty || selected == available)
            Spacer(minLength: 0)
            Button {
                apply {
                    try repository.softDeleteIdeas(selected, in: project.id)
                    batchSelection = nil
                }
            } label: {
                Text("删除").font(CosmosType.font(15)).foregroundStyle(Cosmos.surface)
                    .padding(.horizontal, 26)
                    .frame(minHeight: 44)
                    .background(Cosmos.accessibleAccent.opacity(selected.isEmpty ? 0.38 : 1), in: Capsule())
            }
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("project-batch-delete")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Cosmos.line).frame(height: 1) }
    }

    private var copyButton: some View {
        Button {
            swipeReveal = nil
            copyToast = nil
            showsCopyOptions = true
        } label: {
            Text("复制").font(CosmosType.font(15)).tracking(0.3)
                .foregroundStyle(secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("copy-project")
    }

    /// 色点和标题共享点击范围，计数仍可单独被读到。
    private func header(activeCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 17) {
                Circle().fill(Cosmos.planet(project.colorToken, increased: contrast == .increased))
                    .frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(project.name).font(CosmosType.font(27, medium: true)).tracking(1)
                        .foregroundStyle(Cosmos.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits([.isHeader, .isButton])
                        .accessibilityAction(.default, onEditProject)
                        .accessibilityHint("编辑项目")
                        .accessibilityIdentifier("project-header")
                    Text("\(activeCount) 个念头").font(CosmosType.font(12)).tracking(0.3)
                        .monospacedDigit().foregroundStyle(secondary)
                        .accessibilityIdentifier("project-count")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onEditProject)
            Text("把关于\(project.name)的念头，都放在这里。")
                .font(CosmosType.font(13)).foregroundStyle(secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 28)
        .padding(.bottom, 10)
    }

    /// 整张有效卡片都能打开编辑。序号随显示次序变化。
    private func activeRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat) -> some View {
        let number = String(format: "%02d", index)
        return ProjectSwipeRow(
            id: idea.id, reveal: $swipeReveal,
            rightSwipe: .init(title: "移回画布", identifier: "project-swipe-move", width: 96,
                              ink: Cosmos.color(0x5F6E62), action: { onMoveToCanvas(idea) }),
            leftSwipe: .init(title: "删除", identifier: "project-swipe-delete", width: 54,
                             ink: Cosmos.danger, action: { softDelete(idea) })
        ) {
            Button {
                swipeReveal = nil
                onEditIdea(idea.id)
            } label: {
                ideaPreview(idea, number: number, numberColumn: numberColumn)
                .padding(.horizontal, 17)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Cosmos.ink.opacity(0.06)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第\(number)条，\(idea.text)")
            .accessibilityAction(named: "移回画布") {
                swipeReveal = nil
                onMoveToCanvas(idea)
            }
            .accessibilityAction(named: "删除") { softDelete(idea) }
        }
    }

    /// 有效卡片在普通与批量模式下共用正文和时间。
    private func ideaPreview(_ idea: IdeaRecord, number: String, numberColumn: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            rowNumber(number, width: numberColumn, color: secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(idea.text).font(CosmosType.font(15)).lineSpacing(4).lineLimit(4)
                    .foregroundStyle(Cosmos.ink)
                Text(timeLabel(idea.createdAt)).font(CosmosType.font(11)).foregroundStyle(secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 默认只露出一行淡字，点击时才插入已删除记录。
    private func deletedToggle(count: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24)) {
                swipeReveal = nil
                showsDeleted.toggle()
            }
        } label: {
            Text("已删除 \(count)").font(CosmosType.font(11)).tracking(0.4)
                .foregroundStyle(deletedNumber)
                .padding(.leading, 5)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 3)
        .accessibilityIdentifier("project-deleted-toggle")
        .accessibilityValue(showsDeleted ? "已展开" : "已收起")
    }

    /// 展开态使用完整正文与同一序号列，恢复操作保留原有数据入口。
    private func deletedRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat) -> some View {
        let number = String(format: "%02d", index)
        return ProjectSwipeRow(
            id: idea.id, reveal: $swipeReveal,
            rightSwipe: .init(title: "恢复", identifier: "project-swipe-restore", width: 88,
                              ink: Cosmos.surface, fill: Cosmos.planet("sage"), fontSize: 15,
                              tracking: 0.4, action: { restore(idea) }),
            leftSwipe: .init(title: "彻底删除", identifier: "project-swipe-purge", width: 108,
                             ink: Cosmos.surface, fill: Cosmos.danger, fontSize: 14,
                             tracking: 0.3, action: { requestPurge(idea) })
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                rowNumber(number, width: numberColumn, color: deletedNumber)
                VStack(alignment: .leading, spacing: 4) {
                    Text(idea.text).font(CosmosType.font(15)).lineSpacing(4)
                        .strikethrough(true, color: secondary).foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("已删除，第\(number)条，\(idea.text)")
                        .accessibilityAction(named: "恢复") { restore(idea) }
                        .accessibilityAction(named: "彻底删除") { requestPurge(idea) }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { recoveryActions(idea) }
                        VStack(alignment: .leading, spacing: 0) { recoveryActions(idea) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 17)
            .background(Cosmos.canvas)
        }
    }

    private func rowNumber(_ label: String, width: CGFloat, color: Color) -> some View {
        Text(label).font(CosmosType.font(12)).monospacedDigit().foregroundStyle(color)
            .frame(width: width, alignment: .leading)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func recoveryActions(_ idea: IdeaRecord) -> some View {
        actionButton("恢复") { restore(idea) }
        actionButton("彻底删除") { requestPurge(idea) }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(CosmosType.font(12)).foregroundStyle(Cosmos.accessibleInk)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// 相邻日期使用稿面中的短时间文案，更早的记录使用本机日期格式。
    private func timeLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return Date.now.timeIntervalSince(date) < 60 ? "刚刚" : "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// 关闭滑动状态并保存可恢复的删除时间。
    private func softDelete(_ idea: IdeaRecord) {
        swipeReveal = nil
        apply { try repository.softDeleteIdea(idea.id) }
    }

    /// 恢复沿用原记录，列表按原创建时间重排。
    private func restore(_ idea: IdeaRecord) {
        swipeReveal = nil
        apply { try repository.restoreIdea(idea.id) }
    }

    /// 无论从哪里触发彻底删除，都先显示同一个确认框。
    private func requestPurge(_ idea: IdeaRecord) {
        swipeReveal = nil
        purging = idea
    }

    /// 事务成功后更新可见记录，保存失败继续显示原有数据。
    private func apply(_ operation: () throws -> Void) {
        do {
            try withAnimation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24), operation)
        } catch BoardRepositoryError.saveFailed {
            onNotice("没能保存，念头还在这里。")
        } catch {
            onNotice(error.localizedDescription)
        }
    }

    /// 系统选项卡用实际计数，增大字体时可以上拉或滚动。
    private func copyOptions(activeCount: Int, deletedCount: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("复制「\(project.name)」").font(CosmosType.font(17, medium: true)).tracking(0.2)
                    .foregroundStyle(Cosmos.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 12)
                VStack(spacing: 0) {
                    copyOption("复制全部（包括已删除）", detail: "\(activeCount) 条有效，\(deletedCount) 条已删除",
                               id: "copy-project-all", scope: .all)
                    Rectangle().fill(Cosmos.line).frame(height: 1).accessibilityHidden(true)
                    copyOption("复制项目和想法", detail: "\(activeCount) 个念头，不含已删除",
                               id: "copy-project-active", scope: .active)
                    Rectangle().fill(Cosmos.line).frame(height: 1).accessibilityHidden(true)
                    copyOption("只复制想法", detail: "仅复制 \(activeCount) 条有效念头",
                               id: "copy-project-ideas", scope: .ideas)
                }
                .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 16))
                Button { showsCopyOptions = false } label: {
                    Text("取消").font(CosmosType.font(15)).foregroundStyle(secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("copy-project-cancel")
                .padding(.top, 5)
            }
            .padding(.horizontal, 24)
            .padding(.top, 19)
            .padding(.bottom, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.medium, .large] : [.height(284), .large])
        .presentationBackground(Cosmos.surface)
        .presentationCornerRadius(32)
        .presentationDragIndicator(.visible)
    }

    /// 整行可以点击，标题和说明以一个无障碍按钮朗读。
    private func copyOption(_ title: String, detail: String, id: String, scope: ProjectCopyScope) -> some View {
        Button { copyProject(scope) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
                Text(detail).font(CosmosType.font(11)).foregroundStyle(secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 51, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityIdentifier(id)
    }

    /// 仅在明确选择后写入剪贴板，计数与写入文字同时生成。
    private func copyProject(_ scope: ProjectCopyScope) {
        let content = repository.copyContent(for: project, scope: scope)
        UIPasteboard.general.string = content.text
        pendingCopyCount = content.count
        showsCopyOptions = false
    }

    /// 等系统选项卡完全退出，再显示并播报成功提示。
    private func showCopyToast() {
        guard let count = pendingCopyCount else { return }
        pendingCopyCount = nil
        let toast = CopyToast(text: "已复制 \(count) 条念头")
        copyToast = toast
        AccessibilityNotification.Announcement(toast.text).post()
    }

    /// 提示悬浮在列表上方，既不推动卡片，也不拦截触摸。
    @ViewBuilder
    private func copyToastOverlay() -> some View {
        if let copyToast {
            Text(copyToast.text).font(CosmosType.font(14)).foregroundStyle(Cosmos.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(minHeight: 36)
                .background(Cosmos.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Cosmos.line))
                .padding(.horizontal, 22)
                .accessibilityIdentifier("project-copy-toast")
                .allowsHitTesting(false)
        }
    }
}

private struct ProjectSwipeReveal: Equatable {
    enum Direction: Equatable { case left, right }

    let ideaID: UUID
    let direction: Direction
}

/// 卡片只在自己的槽里跟手。松手仅展开操作，只有按钮可以提交。
private struct ProjectSwipeRow<Content: View>: View {
    struct Action {
        let title: String
        let identifier: String
        let width: CGFloat
        let ink: Color
        var fill: Color = .clear
        var fontSize: CGFloat = 13
        var tracking: CGFloat = 0.5
        let action: () -> Void
    }

    let id: UUID
    @Binding var reveal: ProjectSwipeReveal?
    let rightSwipe: Action
    let leftSwipe: Action
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var widthScale: CGFloat = 1
    @State private var dragStart: ProjectSwipeReveal.Direction?
    @State private var dragOffset: CGFloat?
    @State private var fallbackAxis: Axis?
    @GestureState private var fallbackGestureActive = false

    private var settledDirection: ProjectSwipeReveal.Direction? {
        reveal?.ideaID == id ? reveal?.direction : nil
    }

    private var offset: CGFloat { dragOffset ?? position(settledDirection) }

    var body: some View {
        if #available(iOS 18.0, *) {
            positionedRow.gesture(ProjectRowPan(onUpdate: updateDrag, onEnd: finishDrag, onCancel: cancelDrag))
        } else {
            positionedRow.simultaneousGesture(fallbackDrag)
                .onChange(of: fallbackGestureActive) { _, active in
                    if !active {
                        fallbackAxis = nil
                        cancelDrag()
                    }
                }
        }
    }

    private var positionedRow: some View {
        content()
            .offset(x: offset)
            .background {
                GeometryReader { geometry in
                    if offset > 0 {
                        button(rightSwipe, direction: .right, height: geometry.size.height)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if offset < 0 {
                        button(leftSwipe, direction: .left, height: geometry.size.height)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .contentShape(Rectangle())
    }

    /// 拖动时只绘制操作。完全露出并松手后才提供点击和无障碍命中。
    private func button(_ action: Action, direction: ProjectSwipeReveal.Direction, height: CGFloat) -> some View {
        let enabled = dragOffset == nil && direction == settledDirection
        return Button {
            reveal = nil
            action.action()
        } label: {
            Text(action.title).font(CosmosType.font(action.fontSize)).tracking(action.tracking)
                .foregroundStyle(action.ink)
                .frame(width: action.width * widthScale, height: height)
                .background(action.fill)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(action.identifier)
        .accessibilityHidden(!enabled)
        .allowsHitTesting(enabled)
    }

    /// 固定槽宽随动态字体缩放，确保文字完整露出。
    private func position(_ direction: ProjectSwipeReveal.Direction?) -> CGFloat {
        switch direction {
        case .right: rightSwipe.width * widthScale
        case .left: -leftSwipe.width * widthScale
        case nil: 0
        }
    }

    /// 打开一张卡片会关闭其他卡片，从已展开处反向滑动只能收起本张。
    private func updateDrag(_ translation: CGFloat) {
        if dragOffset == nil {
            dragStart = settledDirection
            if reveal?.ideaID != id { reveal = nil }
        }
        let minOffset = dragStart == .right ? 0 : position(.left)
        let maxOffset = dragStart == .left ? 0 : position(.right)
        dragOffset = max(minOffset, min(maxOffset, position(dragStart) + translation))
    }

    /// 只在水平行程达到阈值时改变展开方向，提交数据由独立按钮负责。
    private func finishDrag(_ translation: CGFloat) {
        guard dragOffset != nil else { return }
        var destination = dragStart
        if translation >= 26 {
            destination = dragStart == .left ? nil : .right
        } else if translation <= -26 {
            destination = dragStart == .right ? nil : .left
        }
        withAnimation(.easeOut(duration: reduceMotion ? 0.10 : 0.18)) {
            reveal = destination.map { ProjectSwipeReveal(ideaID: id, direction: $0) }
            cancelDrag()
        }
    }

    /// 系统取消水平手势时回到上一次松手的位置。
    private func cancelDrag() {
        dragStart = nil
        dragOffset = nil
    }

    /// iOS 17 使用同时手势，先锁首个方向，再跟踪本行的水平位移。
    private var fallbackDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($fallbackGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                let delta = value.translation
                if fallbackAxis == nil {
                    fallbackAxis = abs(delta.width) > abs(delta.height) ? .horizontal : .vertical
                }
                if fallbackAxis == .horizontal { updateDrag(delta.width) }
            }
            .onEnded { value in
                if fallbackAxis == .horizontal { finishDrag(value.translation.width) }
                fallbackAxis = nil
            }
    }
}

/// 先判断水平速度再接管，这样普通竖滑仍由项目列表接收。
@available(iOS 18.0, *)
private struct ProjectRowPan: UIGestureRecognizerRepresentable {
    let onUpdate: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void
    let onCancel: () -> Void

    /// 由 SwiftUI 保留代理，UIKit 自身只弱引用它。
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    /// 用单指平移识别，水平滑动时取消下层按钮的点击。
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    /// 平移量以未移动的行容器为基准，避免卡片移动时累计误差。
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed: onUpdate(translation)
        case .ended: onEnd(translation)
        case .cancelled, .failed: onCancel()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// 开始时以速度区分横滑与列表竖滑。
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        /// 列表先等待行手势判断方向，竖滑被拒绝后马上交还给滚动。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}
