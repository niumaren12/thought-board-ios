import SwiftUI
import UIKit
import CoreTransferable

private struct ProjectIdeaReorder: Codable, Transferable {
    let id: UUID
    let scope: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data).visibility(.ownProcess)
    }
}

struct ProjectDetail: View {
    private enum RowIdentity: Hashable {
        case header
        case active(UUID)
        case deleted(UUID)
    }

    let project: ProjectRecord
    let repository: BoardRepository
    let capture: VoiceCaptureState?
    @Binding var lastSave: UUID?
    let onEditIdea: (UUID) -> Void
    let onEditProject: () -> Void
    let onMoveToUnclassified: (IdeaRecord) -> Void
    let onNotice: (String, (() -> Void)?) -> Void
    let notice: Notice?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(BoardAppearance.self) private var appearance
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 30
    @ScaledMetric private var ideaSize: CGFloat = 15
    @State private var showsDeleted = false
    @State private var headerScrolled = false
    @State private var waitingExpanded = true
    @State private var waitingTarget: Bool?
    @State private var purging: IdeaRecord?
    @State private var swipeReveal: ProjectSwipeReveal?
    @State private var showsProjectActions = false
    @State private var dockHasContent = false
    @State private var actionsBarHeight: CGFloat = 44
    @State private var copyToast: CopyToast?
    @State private var dockAvailableHeight: CGFloat = 0
    @State private var dockExpanded = false
    @State private var batchSelection: Set<UUID>?
    @State private var pendingDeletion: DeletionRequest?
    @State private var reorderScope = UUID()
    @State private var reorderTarget: UUID?
    @ScaledMetric(relativeTo: .body) private var indexWidth: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var extraDigitWidth: CGFloat = 8

    /// 只删除弹窗出现时选定的记录，确认期间同步进来的新念头不在其中。
    private struct DeletionRequest {
        let ids: Set<UUID>
        let allIdeas: Bool
        var waitingCount = 0
    }

    private static let deletionInk = Cosmos.color(0xBA362D)

    private struct CopyToast: Identifiable {
        let id = UUID()
        let text: String
    }

    var body: some View {
        let active = repository.activeIdeas(in: project.id)
        let main = active.filter { !$0.isWaiting }
        let waiting = active.filter(\.isWaiting)
        let deleted = repository.deletedIdeas(in: project.id)
        let numberColumn = indexWidth + CGFloat(max(0, String(active.count + deleted.count).count - 2)) * extraDigitWidth

        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        header(activeCount: active.count, deletedCount: deleted.count)
                            .id(RowIdentity.header)
                        ForEach(Array(main.enumerated()), id: \.element.id) { index, idea in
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
                        waitingHeader(waiting.count)
                        if waitingExpanded || batchSelection != nil {
                            ForEach(waiting) { idea in
                                Group {
                                    if let batchSelection {
                                        batchRow(idea, index: 0, numberColumn: numberColumn,
                                                 selected: batchSelection.contains(idea.id))
                                    } else {
                                        activeRow(idea, index: 0, numberColumn: numberColumn)
                                    }
                                }
                                .id(RowIdentity.active(idea.id))
                            }
                        }
                        if !deleted.isEmpty {
                            deletedToggle(count: deleted.count).disabled(batchSelection != nil)
                            if showsDeleted && batchSelection == nil {
                                ForEach(Array(deleted.enumerated()), id: \.element.id) { index, idea in
                                    deletedRow(idea, index: main.count + index + 1, numberColumn: numberColumn)
                                        .id(RowIdentity.deleted(idea.id))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 15)
                }
                .coordinateSpace(name: "project-list")
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
                .onChange(of: dockExpanded ? nil : lastSave, initial: true) { _, id in
                    guard let id, active.contains(where: { $0.id == id }) else { return }
                    scroll.scrollTo(RowIdentity.header, anchor: .top)
                    lastSave = nil
                }
            }
            if let notice, !dockExpanded {
                QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
            }
            // 多选时保留操作栏高度，避免列表在切换时跳行。
            if !dockHasContent, capture?.draft.text.isEmpty == true {
                if batchSelection == nil {
                    projectActionsBar(active: main.filter { $0.entryKind == .idea }, waitingCount: waiting.count)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsBarHeight = $0 }
                } else {
                    Color.clear.frame(height: actionsBarHeight).allowsHitTesting(false)
                }
            }
            if let batchSelection {
                batchBar(active: active, selection: batchSelection)
            } else if let capture {
                InputDock(placeholder: "在「\(project.name)」里记一个念头…", capture: capture,
                          onFocus: { _ in },
                          maximumHeight: dockAvailableHeight - 8,
                          upperContentHeight: notice == nil ? 0 : 52,
                          onExpanded: { dockExpanded = $0 }, onContentsChanged: { dockHasContent = $0 },
                          inputIdentifier: "project-idea-input")
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockAvailableHeight = $0 }
        .overlay(alignment: .top, content: copyToastOverlay)
        .accessibilityHidden(showsProjectActions)
        .overlay(alignment: .topTrailing) {
            if showsProjectActions { projectMenuOverlay }
        }
        .background(appearance.background.ignoresSafeArea())
        .navigationBarBackButtonHidden()
        .background(ProjectEdgePop(isSelecting: batchSelection != nil, exitSelection: cancelSelection))
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(appearance.background, for: .navigationBar)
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
        .onChange(of: deleted.count) { _, current in
            if current == 0 { showsDeleted = false }
        }
        .task(id: copyToast?.id) {
            guard let id = copyToast?.id else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, copyToast?.id == id else { return }
            copyToast = nil
        }
        .alert(pendingDeletion?.allIdeas == true
               ? "删除「\(project.name)」的所有念头？"
               : "删除这 \(pendingDeletion?.ids.count ?? 0) 个念头？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { request in
            Button(request.allIdeas ? "全部删除" : "删除", role: .destructive) {
                apply {
                    try repository.softDeleteIdeas(request.ids, in: project.id, ordinaryOnly: request.allIdeas)
                    cancelSelection()
                }
            }
            Button("取消", role: .cancel) {}
        } message: { request in
            Text(request.allIdeas
                 ? "将把 \(request.ids.count) 条念头移入「已删除」，可随时恢复。项目本身会保留。" + (request.waitingCount > 0 ? "\n「等等」中的 \(request.waitingCount) 条念头会保留。" : "")
                 : "之后可在已删除中恢复。")
        }
        .alert("彻底删除这个念头？", isPresented: Binding(
            get: { purging != nil }, set: { if !$0 { purging = nil } }
        ), presenting: purging) { idea in
            Button("彻底删除", role: .destructive) { apply { try repository.permanentlyDeleteIdea(idea.id) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("删除后无法恢复。") }
    }

    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }
    private var deletedNumber: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }

    private var backButton: some View {
        RoundControl(icon: "chevron.left", label: "返回", size: 44) {
            if batchSelection != nil { cancelSelection() }
            else { dismiss() }
        }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if batchSelection != nil {
            Button(action: cancelSelection) {
                Text("取消").font(CosmosType.font(15)).foregroundStyle(secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("project-batch-cancel")
        } else {
            HStack(spacing: 10) {
                if headerScrolled { selectButton }
                projectActions
            }
        }
    }

    /// 计数行滚出屏幕后，把入口移到右上角，不需要滚回顶部。
    private var selectButton: some View {
        Button("选择") { beginSelection() }
            .font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.plain)
            .disabled(capture?.isCapturing == true)
            .accessibilityIdentifier("project-select")
    }

    /// 只在有效卡片显示勾选圆，保留相同的编号、文字和时间排版。
    @ViewBuilder
    private func batchRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat, selected: Bool) -> some View {
        let number = String(format: "%02d", index)
        let row = Button {
            guard var batchSelection else { return }
            if selected { batchSelection.remove(idea.id) } else { batchSelection.insert(idea.id) }
            self.batchSelection = batchSelection
        } label: {
            HStack(spacing: 0) {
                ideaPreview(idea, number: number, numberColumn: numberColumn)
                    .frame(minHeight: 44)
                Circle()
                    .fill(selected ? Cosmos.ink : .clear)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                        } else {
                            Circle().strokeBorder(Cosmos.ink, lineWidth: 2)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
            .modifier(ActiveCardSurface(fill: selected ? Cosmos.color(ThemeTokens.Color.selectedCard) : Cosmos.surface))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(idea.isWaiting ? "等等，\(idea.text)" : "第\(number)条，\(idea.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])

        // 多选中的横滑不执行操作，也不会被卡片视为点按。
        if #available(iOS 18.0, *) {
            row.gesture(ProjectRowPan(onUpdate: { _ in }, onEnd: { _ in }, onCancel: {}))
        } else {
            row
        }
    }

    /// 全选以当前有效项为准，删除以确认时的稳定标识为准。
    private func batchBar(active: [IdeaRecord], selection: Set<UUID>) -> some View {
        let available = Set(active.map(\.id))
        let selected = selection.intersection(available)
        let allSelected = !available.isEmpty && selected == available
        return HStack(spacing: 8) {
            Text("已选 \(selected.count)").font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { batchSelection = allSelected ? [] : available } label: {
                Text(allSelected ? "取消全选" : "全选")
                    .font(CosmosType.font(15)).foregroundStyle(Cosmos.ink)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(available.isEmpty)
            .accessibilityIdentifier("project-batch-toggle-all")
            Button { pendingDeletion = DeletionRequest(ids: selected, allIdeas: false) } label: {
                Text("删除").font(CosmosType.font(15))
                    .foregroundStyle(selected.isEmpty ? Cosmos.secondary : Self.deletionInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("project-batch-delete")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Cosmos.line).frame(height: 1) }
    }

    /// 工具栏入口保留 44pt 命中区域。
    private var projectActions: some View {
        ProjectActionButton(ink: Cosmos.ink) { showsProjectActions.toggle() }
            .frame(width: 44, height: 44)
            .background(.white, in: Circle())
            .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
    }

    /// 按最长标签排布，点菜单外区域可关闭。
    private var projectMenuOverlay: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { showsProjectActions = false }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                projectMenuItem("编辑项目", icon: "pencil", id: "project-edit") {
                    capture?.interrupted()
                    swipeReveal = nil
                    onEditProject()
                }
                projectMenuItem("复制全部", icon: "doc.on.doc.fill", id: "copy-project-all") {
                    copyProject(.all)
                }
                .accessibilityHint("包含已删除的念头")
            }
            .fixedSize(horizontal: true, vertical: false)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Cosmos.line)
                    .allowsHitTesting(false)
            }
            .shadow(color: Cosmos.ink.opacity(0.10), radius: 10, y: 4)
            .padding(.trailing, 16)
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { showsProjectActions = false }
        }
    }

    /// 菜单按最长一行的文字和图标定宽。
    private func projectMenuItem(_ title: String, icon: String, id: String,
                                 action: @escaping () -> Void) -> some View {
        Button {
            showsProjectActions = false
            action()
        } label: {
            Label(title, systemImage: icon).font(.subheadline).foregroundStyle(Cosmos.ink)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    /// 离开多选后恢复原列表、已删除区和输入草稿。
    private func cancelSelection() {
        pendingDeletion = nil
        batchSelection = nil
    }

    /// 色点和标题共享点击范围，计数仍可单独被读到。
    private func header(activeCount: Int, deletedCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { if batchSelection == nil { onEditProject() } } label: {
                HStack(spacing: 10) {
                    Circle().fill(Cosmos.planet(project.colorToken, increased: contrast == .increased))
                        .frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(project.name).font(.system(size: titleSize, weight: .bold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Cosmos.ink)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("编辑项目")
            .accessibilityIdentifier("project-header")
            .disabled(batchSelection != nil)
            Text(appearance.playful ? "\(project.name)的事，一件一件来。" : "这个项目里的念头")
                .font(.subheadline).foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
                .lineLimit(2)
            HStack {
                Text("念头 · \(activeCount)")
                    .font(.footnote).foregroundStyle(Cosmos.ink)
                    .padding(.horizontal, 12).frame(minHeight: 30)
                    .background(Cosmos.color(ThemeTokens.Color.anytime), in: Capsule())
                    .accessibilityLabel("\(activeCount) 个念头 · 已删除 \(deletedCount)")
                    .accessibilityIdentifier("project-count")
                    .frame(minHeight: 44)
                    .background(waitingTarget == false ? Cosmos.thoughtStroke : Color.clear, in: Capsule())
                    .dropDestination(for: ProjectIdeaReorder.self) { items, _ in
                        transfer(items, waiting: false)
                    } isTargeted: { waitingTarget = $0 ? false : nil }
                Spacer()
                if batchSelection == nil && !headerScrolled && activeCount > 0 { selectButton }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.frame(in: .named("project-list")).minY < 0
            } action: { headerScrolled = $0 }
        }
        .padding(.top, 14)
    }

    /// 即使没有内容也保留落点。折叠时拖入会重新展开。
    private func waitingHeader(_ count: Int) -> some View {
        Button {
            waitingExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: waitingExpanded || batchSelection != nil ? "chevron.down" : "chevron.right")
                Text("等等 · \(count)")
                Spacer()
                Text(count == 0 ? "拖到这里，复制时跳过" : "复制时跳过").font(.caption)
            }
            .font(.subheadline).foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(waitingTarget == true ? Cosmos.thoughtStroke : Color.clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(batchSelection != nil)
        .accessibilityIdentifier("project-waiting")
        .accessibilityValue(waitingExpanded ? "已展开" : "已折叠")
        .dropDestination(for: ProjectIdeaReorder.self) { items, _ in
            transfer(items, waiting: true)
        } isTargeted: { waitingTarget = $0 ? true : nil }
    }

    /// 跨区只变更当前条的分组，不按拖入顺序批量改写其他条。
    private func transfer(_ items: [ProjectIdeaReorder], waiting: Bool) -> Bool {
        waitingTarget = nil
        guard batchSelection == nil, items.count == 1, let item = items.first, item.scope == reorderScope,
              let idea = repository.activeIdeas(in: project.id).first(where: { $0.id == item.id }),
              idea.isWaiting != waiting else { return false }
        do {
            let undo = try repository.setWaiting(idea, waiting: waiting)
            if waiting { waitingExpanded = true }
            onNotice(waiting ? "已移入等等" : "已移回念头") {
                do {
                    if try !repository.undoIdeaOrder(undo) { onNotice("项目已变化，无法撤销。", nil) }
                } catch { onNotice("没能撤销，请再试一次。", nil) }
            }
            return true
        } catch {
            onNotice(error.localizedDescription, nil)
            return false
        }
    }

    /// 整张卡片长按拖动，轻点编辑。保留选择圆占位，切换模式时文字不跳行。
    private func activeRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat) -> some View {
        let number = String(format: "%02d", index)
        let edit = {
            swipeReveal = nil
            onEditIdea(idea.id)
        }
        return ProjectSwipeRow(
            id: idea.id, reveal: $swipeReveal,
            rightSwipe: .init(
                title: "移到未分类", identifier: "project-swipe-move", width: 96,
                ink: Cosmos.color(0x5F6E62), action: { onMoveToUnclassified(idea) }
            ),
            leftSwipe: .init(title: "删除", identifier: "project-swipe-delete", width: 54,
                             ink: Cosmos.danger, action: { softDelete(idea) })
        ) {
            ideaPreview(idea, number: number, numberColumn: numberColumn)
                .padding(.trailing, 44)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .modifier(ActiveCardSurface(fill: reorderTarget == idea.id ? Cosmos.thoughtStroke : Cosmos.surface))
                .contentShape(Rectangle())
                .onTapGesture(perform: edit)
                .draggable(ProjectIdeaReorder(id: idea.id, scope: reorderScope)) {
                    ideaPreview(idea, number: number, numberColumn: numberColumn)
                        .frame(maxWidth: 260).padding(12)
                        .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(idea.isWaiting ? "等等，\(idea.text)" : "第\(number)条，\(idea.text)")
                .accessibilityAction(.default) { edit() }
                .accessibilityAction(named: "选择") { beginSelection(with: idea.id) }
                .accessibilityActions {
                    if idea.entryKind == .idea {
                        Button(idea.isWaiting ? "移回念头" : "移入等等") {
                            _ = transfer([ProjectIdeaReorder(id: idea.id, scope: reorderScope)], waiting: !idea.isWaiting)
                        }
                    }
                }
                .accessibilityActions {
                    Button("移到未分类") {
                        swipeReveal = nil
                        onMoveToUnclassified(idea)
                    }
                }
                .accessibilityAction(named: "删除") { softDelete(idea) }
                .accessibilityAction(named: "上移") { moveIdea(idea.id, by: -1) }
                .accessibilityAction(named: "下移") { moveIdea(idea.id, by: 1) }
                .dropDestination(for: ProjectIdeaReorder.self) { items, _ in
                guard items.count == 1, let item = items.first, item.scope == reorderScope else { return false }
                reorderTarget = nil
                let rows = repository.activeIdeas(in: project.id)
                guard let source = rows.first(where: { $0.id == item.id }) else { return false }
                if source.isWaiting != idea.isWaiting { return transfer(items, waiting: idea.isWaiting) }
                let ids = rows.map(\.id)
                guard let target = ids.firstIndex(of: idea.id) else { return false }
                return moveIdea(item.id, to: target, among: ids)
            } isTargeted: { targeted in
                if targeted { reorderTarget = idea.id }
                else if reorderTarget == idea.id { reorderTarget = nil }
            }
        }
    }

    private func beginSelection(with id: UUID? = nil) {
        capture?.interrupted()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        swipeReveal = nil
        reorderTarget = nil
        batchSelection = id.map { [$0] } ?? []
    }

    private func moveIdea(_ id: UUID, by offset: Int) {
        let rows = repository.activeIdeas(in: project.id)
        let ids = rows.map(\.id)
        guard let from = ids.firstIndex(of: id), rows.indices.contains(from + offset),
              rows[from].isWaiting == rows[from + offset].isWaiting else { return }
        _ = moveIdea(id, to: from + offset, among: ids)
    }

    private func moveIdea(_ id: UUID, to target: Int, among ids: [UUID]) -> Bool {
        guard batchSelection == nil, ids.indices.contains(target),
              let from = ids.firstIndex(of: id), from != target else { return false }
        var reordered = ids
        reordered.remove(at: from)
        reordered.insert(id, at: target)
        do {
            guard let undo = try repository.reorderIdeas(reordered, in: project.id) else { return false }
            onNotice("已调整念头顺序", {
                do {
                    if try !repository.undoIdeaOrder(undo) {
                        onNotice("念头顺序已变化，无法撤销排序。", nil)
                    }
                } catch { onNotice("没能撤销排序，请再试一次。", nil) }
            })
            return true
        } catch {
            onNotice("没能保存排序，已保留原顺序。", nil)
            return false
        }
    }

    /// 有效卡片在普通与批量模式下共用正文和时间。
    private func ideaPreview(_ idea: IdeaRecord, number: String, numberColumn: CGFloat) -> some View {
        let tints = appearance.palette.colors.tints
        let tint = tints[max(0, (Int(number) ?? 1) - 1) % tints.count]
        return HStack(spacing: 12) {
            Text(idea.isWaiting ? "⋯" : number).font(.caption.monospacedDigit())
                .foregroundStyle(Cosmos.ink)
                .frame(minWidth: max(32, numberColumn), minHeight: 32)
                .background(Cosmos.color(tint), in: Capsule())
            VStack(alignment: .leading, spacing: 3) {
                Text(idea.listTitle).font(.system(size: ideaSize, weight: .medium))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .foregroundStyle(idea.isWaiting ? Cosmos.color(ThemeTokens.Color.secondaryText) : Cosmos.ink)
                Text(idea.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(secondary)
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
        .accessibilityValue(showsDeleted && batchSelection == nil ? "已展开" : "已收起")
    }

    /// 展开态使用完整正文与同一序号列，恢复操作保留原有数据入口。
    private func deletedRow(_ idea: IdeaRecord, index: Int, numberColumn: CGFloat) -> some View {
        let number = String(format: "%02d", index)
        return ProjectSwipeRow(
            id: idea.id, reveal: $swipeReveal,
            rightSwipe: .init(title: "恢复", identifier: "project-swipe-restore", width: 54,
                              ink: Cosmos.color(0x5F6E62), action: { restore(idea) }),
            leftSwipe: .init(title: "彻底删除", identifier: "project-swipe-purge", width: 96,
                             ink: Cosmos.danger, action: { requestPurge(idea) })
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                rowNumber(number, width: numberColumn, color: deletedNumber)
                VStack(alignment: .leading, spacing: 4) {
                    Text(idea.listTitle).font(CosmosType.font(15)).lineSpacing(4)
                        .strikethrough(true, color: secondary).foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("已删除，第\(number)条，\(idea.text)")
                        .accessibilityAction(named: "恢复") { restore(idea) }
                        .accessibilityAction(named: "彻底删除") { requestPurge(idea) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 17)
            .frame(minHeight: 44)
            .background(appearance.background)
        }
    }

    private func rowNumber(_ label: String, width: CGFloat, color: Color) -> some View {
        Text(label).font(CosmosType.font(12)).monospacedDigit().foregroundStyle(color)
            .frame(width: width, alignment: .leading)
            .accessibilityHidden(true)
    }

    /// 关闭滑动状态并保存可恢复的删除时间。
    private func softDelete(_ idea: IdeaRecord) {
        swipeReveal = nil
        apply {
            try repository.softDeleteIdea(idea.id)
            showsDeleted = false
        }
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
            onNotice("没能保存，念头还在这里。", nil)
        } catch {
            onNotice(error.localizedDescription, nil)
        }
    }

    /// 空稿时左侧删除全部，右侧复制。删除仍要二次确认，且不清空已删除区。
    private func projectActionsBar(active: [IdeaRecord], waitingCount: Int) -> some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            Button {
                swipeReveal = nil
                pendingDeletion = DeletionRequest(ids: Set(active.map(\.id)), allIdeas: true, waitingCount: waitingCount)
            } label: {
                Text("删除所有念头")
                    .foregroundStyle(active.isEmpty ? Cosmos.secondary : Self.deletionInk)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled(active.isEmpty || capture?.isCapturing == true)
            .accessibilityHint("不含等等、待办和备忘录。确认后移入本项目的已删除，可恢复")
            .accessibilityIdentifier("delete-project-ideas")
            Spacer(minLength: 0)
            Button { copyProject(.active) } label: {
                Label("复制项目和想法", systemImage: "doc.on.doc")
                    .foregroundStyle(Cosmos.secondary)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("copy-project-active")
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 写入剪贴板并立即播报提示。提示沿用页面现有的三秒寿命。
    private func copyProject(_ scope: ProjectCopyScope) {
        let content = repository.copyContent(for: project, scope: scope)
        UIPasteboard.general.string = content.text
        let toast = CopyToast(text: "已复制 \(content.count) 条念头")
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

/// 保留 UIKit 工具栏按钮的命中尺寸和无障碍标签。
private struct ProjectActionButton: UIViewRepresentable {
    let ink: Color
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let coordinator = context.coordinator
        let button = UIButton(type: .system, primaryAction: UIAction { [weak coordinator] _ in
            coordinator?.tap?()
        })
        button.setImage(UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)),
                        for: .normal)
        button.accessibilityLabel = "项目操作"
        button.accessibilityIdentifier = "project-actions"
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.tap = onTap
        button.tintColor = UIColor(ink)
    }

    final class Coordinator {
        var tap: (() -> Void)?
    }
}

/// 普通和多选有效卡片使用同一边距、轮廓和触控面。
private struct ActiveCardSurface: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        let card = RoundedRectangle(cornerRadius: 16)
        content
            .padding(.leading, 14).padding(.trailing, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 52)
            .background(fill, in: card)
            .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
            .contentShape(Rectangle())
    }
}

struct ProjectSwipeReveal: Equatable {
    enum Direction: Equatable { case left, right }

    let rowID: UUID
    let direction: Direction
}

/// 卡片只在自己的槽里跟手。松手仅展开操作，只有按钮可以提交。
struct ProjectSwipeRow<Content: View>: View {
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
    let rightSwipe: Action?
    let leftSwipe: Action
    var animatesReveal = true
    var pageSwipe: ((CGFloat) -> Void)? = nil
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var widthScale: CGFloat = 1
    @State private var dragStart: ProjectSwipeReveal.Direction?
    @State private var dragOffset: CGFloat?
    @State private var fallbackAxis: Axis?
    @GestureState private var fallbackGestureActive = false

    private var settledDirection: ProjectSwipeReveal.Direction? {
        reveal?.rowID == id ? reveal?.direction : nil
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
                    if offset > 0, let rightSwipe {
                        button(rightSwipe, direction: .right, height: geometry.size.height)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if offset < 0 {
                        button(leftSwipe, direction: .left, height: geometry.size.height)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: animatesReveal ? 16 : 0))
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
        case .right: (rightSwipe?.width ?? 0) * widthScale
        case .left: -leftSwipe.width * widthScale
        case nil: 0
        }
    }

    /// 打开一张卡片会关闭其他卡片，从已展开处反向滑动只能收起本张。
    private func updateDrag(_ translation: CGFloat) {
        if dragOffset == nil {
            dragStart = settledDirection
            if reveal?.rowID != id { reveal = nil }
        }
        let minOffset = dragStart == .right ? 0 : position(.left)
        let maxOffset = dragStart == .left ? 0 : position(.right)
        dragOffset = max(minOffset, min(maxOffset, position(dragStart) + translation))
    }

    /// 只在水平行程达到阈值时改变展开方向，提交数据由独立按钮负责。
    private func finishDrag(_ translation: CGFloat) {
        guard dragOffset != nil else { return }
        if let pageSwipe, dragStart == nil, abs(translation) >= 135 {
            cancelDrag()
            pageSwipe(translation)
            return
        }
        var destination = dragStart
        if translation >= 26 {
            destination = dragStart == .left || rightSwipe == nil ? nil : .right
        } else if translation <= -26 {
            destination = dragStart == .right ? nil : .left
        }
        withAnimation(animatesReveal ? .easeOut(duration: reduceMotion ? 0.10 : 0.18) : nil) {
            reveal = destination.map { ProjectSwipeReveal(rowID: id, direction: $0) }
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
                    let insideRow = value.startLocation.x > 26
                    fallbackAxis = insideRow && abs(delta.width) > abs(delta.height) ? .horizontal : .vertical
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
struct ProjectRowPan: UIGestureRecognizerRepresentable {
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
            return abs(velocity.x) > abs(velocity.y) * 1.15
        }

        /// 系统左缘先判定返回，其他水平起手仍由卡片操作接管。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            guard let edge = other as? UIScreenEdgePanGestureRecognizer else { return false }
            return edge.edges.contains(.left)
        }

        /// 列表先等待行手势判断方向，竖滑被拒绝后马上交还给滚动。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}

/// 自定义返回按钮沿用导航控制器的原生左缘交互。多选优先消费一次返回。
private struct ProjectEdgePop: UIViewControllerRepresentable {
    let isSelecting: Bool
    let exitSelection: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.isSelecting = isSelecting
        controller.exitSelection = exitSelection
        controller.connect()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.disconnect()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var isSelecting = false
        var exitSelection: (() -> Void)?
        private weak var edge: UIGestureRecognizer?
        private weak var previousDelegate: (any UIGestureRecognizerDelegate)?
        private var edgeWasEnabled = false
        private weak var contentGesture: UIGestureRecognizer?
        private var contentWasEnabled = false

        override func loadView() {
            let placeholder = UIView()
            placeholder.isUserInteractionEnabled = false
            view = placeholder
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { disconnect() }
            else { connect() }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            connect()
        }

        /// 仅在项目详情锁定左缘范围，离开时归还 UIKit 原有的代理和开关。
        func connect() {
            guard let navigationController, let edge = navigationController.interactivePopGestureRecognizer else { return }
            if self.edge !== edge {
                disconnect()
                self.edge = edge
                previousDelegate = edge.delegate
                edgeWasEnabled = edge.isEnabled
                if #available(iOS 26.0, *), let content = navigationController.interactiveContentPopGestureRecognizer {
                    contentGesture = content
                    contentWasEnabled = content.isEnabled
                }
            }
            edge.delegate = self
            if !edge.isEnabled { edge.isEnabled = true }
            if contentGesture?.isEnabled == true { contentGesture?.isEnabled = false }
        }

        func disconnect() {
            if let edge, edge.delegate === self {
                edge.delegate = previousDelegate
                edge.isEnabled = edgeWasEnabled
                contentGesture?.isEnabled = contentWasEnabled
            }
            edge = nil
            previousDelegate = nil
            contentGesture = nil
        }

        /// 拒绝竖向起手。识别到多选返回后，结束选择并留在同一项目。
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let navigationController, navigationController.viewControllers.count > 1,
                  navigationController.transitionCoordinator == nil,
                  navigationController.presentedViewController == nil else { return false }
            if let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: gestureRecognizer.view)
                guard abs(velocity.x) > abs(velocity.y) else { return false }
            }
            if isSelecting {
                Task { @MainActor [weak self] in self?.exitSelection?() }
                return false
            }
            return true
        }
    }
}
