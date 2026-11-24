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

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsDeleted = false
    @State private var purging: IdeaRecord?
    @ScaledMetric(relativeTo: .body) private var indexWidth: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var extraDigitWidth: CGFloat = 8

    var body: some View {
        let active = repository.activeIdeas(in: project.id)
        let deleted = repository.deletedIdeas(in: project.id)
        let numberColumn = indexWidth + CGFloat(max(0, String(active.count + deleted.count).count - 2)) * extraDigitWidth

        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header(activeCount: active.count)
                    ForEach(Array(active.enumerated()), id: \.element.id) { index, idea in
                        activeRow(idea, index: index + 1, numberColumn: numberColumn)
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
            InputDock(placeholder: "为\(project.name)添个念头…", text: $draft,
                      onFocus: { _ in }, onSend: onWrite, onSpeak: onSpeak)
        }
        .background(Cosmos.canvas.ignoresSafeArea())
        .navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Cosmos.canvas, for: .navigationBar)
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { backButton }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { copyButton }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { backButton }
                ToolbarItem(placement: .topBarTrailing) { copyButton }
            }
        }
        .onChange(of: deleted.count) { previous, current in
            // 删除后回到收起态；恢复最后一条也结束本次展开。
            if current > previous || current == 0 { showsDeleted = false }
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

    private var copyButton: some View {
        Button(action: copyProject) {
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
        return Button { onEditIdea(idea.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                rowNumber(number, width: numberColumn, color: secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(idea.text).font(CosmosType.font(15)).lineSpacing(4).lineLimit(2...4)
                        .foregroundStyle(Cosmos.ink)
                    Text(timeLabel(idea.createdAt)).font(CosmosType.font(11)).foregroundStyle(secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 17)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .background(Cosmos.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Cosmos.ink.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第\(number)条，\(idea.text)")
        .contextMenu {
            Button("移回画布") { onMoveToCanvas(idea) }
            Button("删除", role: .destructive) { softDelete(idea) }
        }
        .accessibilityAction(named: "移回画布") { onMoveToCanvas(idea) }
        .accessibilityAction(named: "删除") { softDelete(idea) }
    }

    /// 默认只露出一行淡字，点击时才插入已删除记录。
    private func deletedToggle(count: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24)) { showsDeleted.toggle() }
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
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            rowNumber(number, width: numberColumn, color: deletedNumber)
            VStack(alignment: .leading, spacing: 4) {
                Text(idea.text).font(CosmosType.font(15)).lineSpacing(4)
                    .strikethrough(true, color: secondary).foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("已删除，第\(number)条，\(idea.text)")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { recoveryActions(idea) }
                    VStack(alignment: .leading, spacing: 0) { recoveryActions(idea) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 17)
    }

    private func rowNumber(_ label: String, width: CGFloat, color: Color) -> some View {
        Text(label).font(CosmosType.font(12)).monospacedDigit().foregroundStyle(color)
            .frame(width: width, alignment: .leading)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func recoveryActions(_ idea: IdeaRecord) -> some View {
        actionButton("恢复") { apply { try repository.restoreIdea(idea.id) } }
        actionButton("彻底删除") { purging = idea }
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

    private func softDelete(_ idea: IdeaRecord) {
        apply { try repository.softDeleteIdea(idea.id) }
    }

    /// 事务成功后更新可见记录，保存失败继续显示原有数据。
    private func apply(_ operation: () throws -> Void) {
        do {
            try withAnimation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24), operation)
        } catch { onNotice(error.localizedDescription) }
    }

    /// 由用户主动触发，只向系统剪贴板写入纯文本。
    private func copyProject() {
        UIPasteboard.general.string = repository.copyText(for: project)
        onNotice("已复制项目")
    }
}
