import SwiftUI
import UIKit

struct ProjectDetail: View {
    let project: ProjectRecord
    let repository: BoardRepository
    @Binding var draft: String
    let onWrite: () -> Void
    let onSpeak: (VoicePressEvent) -> Void
    let onEditIdea: (UUID) -> Void
    let onEditProject: () -> Void
    let onMoveToCanvas: (IdeaRecord) -> Void
    let onNotice: (String) -> Void
    let onRemoved: () -> Void
    let notice: Notice?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var expanded: UUID?
    @State private var purging: IdeaRecord?
    @State private var confirmingProjectRemoval = false
    @State private var showingRecoveryRequirement = false
    @ScaledMetric(relativeTo: .body) private var indexWidth: CGFloat = 27

    private var active: [IdeaRecord] { repository.activeIdeas(in: project.id) }
    private var deleted: [IdeaRecord] { repository.deletedIdeas(in: project.id) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header
                    let activeItems = active
                    let removedItems = deleted
                    ForEach(Array((activeItems + removedItems).enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 14) {
                            if index == activeItems.count && item.deletedAt != nil {
                                Text("已删除 · \(removedItems.count)")
                                    .font(CosmosType.font(12)).foregroundStyle(secondary)
                                    .padding(.top, 16)
                            }
                            // 同一记录移动分区时刷新行内的编辑、恢复等互斥控件。
                            row(item, index: index + 1).id(item.deletedAt != nil)
                        }
                    }
                    if active.isEmpty {
                        Text(deleted.isEmpty ? "这里还很安静。把相关的念头放进来。" : "暂时没有正在保留的念头。")
                            .font(CosmosType.font(14)).foregroundStyle(secondary)
                            .padding(.vertical, 18)
                    }
                }.padding(.horizontal, 22).padding(.bottom, 15)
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
            ToolbarItem(placement: .topBarLeading) {
                RoundControl(icon: "chevron.left", label: "返回", action: { dismiss() })
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                RoundControl(icon: "doc.on.doc", label: "复制项目", action: copyProject)
                    .accessibilityIdentifier("copy-project")
                Menu {
                    Button("编辑项目", systemImage: "pencil", action: onEditProject)
                    Button("删除项目", systemImage: "trash", role: .destructive) {
                        if deleted.isEmpty { confirmingProjectRemoval = true }
                        else { showingRecoveryRequirement = true }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("项目操作")
            }
        }
        .alert("彻底删除这个念头？", isPresented: Binding(
            get: { purging != nil }, set: { if !$0 { purging = nil } }
        ), presenting: purging) { idea in
            Button("彻底删除", role: .destructive) { apply { try repository.permanentlyDeleteIdea(idea.id) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("删除后无法恢复。") }
        .alert("删除「\(project.name)」？", isPresented: $confirmingProjectRemoval) {
            Button("删除项目", role: .destructive, action: removeProject)
            Button("取消", role: .cancel) {}
        } message: {
            Text("\(active.count) 个念头会移回画布。")
        }
        .alert("请先处理已删除念头", isPresented: $showingRecoveryRequirement) {
            Button("回到项目", role: .cancel) {}
        } message: {
            Text("这个项目还有 \(deleted.count) 个已删除念头，请先恢复或彻底删除。")
        }
    }

    private var secondary: Color { contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(CosmosType.font(27, medium: true))
                        .foregroundStyle(Cosmos.ink).accessibilityAddTraits(.isHeader)
                    Text("\(active.count) 个念头" + (deleted.isEmpty ? "" : " · 已删除 \(deleted.count)"))
                        .font(CosmosType.font(12)).monospacedDigit().foregroundStyle(secondary)
                        .accessibilityIdentifier("project-count")
                }
            }.padding(.top, 8)
            Text("把关于\(project.name)的念头，都放在这里。")
                .font(CosmosType.font(13)).foregroundStyle(secondary)
                .padding(.bottom, 12)
        }
    }

    /// 序号跟随当前列表排序，记录标识始终使用 UUID。
    private func row(_ idea: IdeaRecord, index: Int) -> some View {
        let isDeleted = idea.deletedAt != nil
        let number = String(format: "%02d", index)
        let extraDigits = CGFloat(max(0, String(active.count + deleted.count).count - 2))
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number).font(CosmosType.font(12)).monospacedDigit()
                .foregroundStyle(isDeleted && contrast != .increased ? Cosmos.deletedNumber : secondary)
                .frame(width: indexWidth + extraDigits * 8, alignment: .trailing)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if isDeleted {
                    Text(idea.text).font(CosmosType.font(15)).lineSpacing(4)
                        .strikethrough(true, color: secondary).foregroundStyle(secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("已删除，第\(number)条，\(idea.text)")
                } else {
                    Button { onEditIdea(idea.id) } label: {
                        Text(idea.text).font(CosmosType.font(15)).lineSpacing(4).lineLimit(4)
                            .foregroundStyle(Cosmos.ink).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("第\(number)条，\(idea.text)")
                }
                if let deletedAt = idea.deletedAt {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { recoveryActions(idea) }
                        VStack(alignment: .leading, spacing: 0) { recoveryActions(idea) }
                    }.foregroundStyle(Cosmos.accessibleInk)
                    Text(deletedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(CosmosType.font(11)).foregroundStyle(secondary)
                } else {
                    Text(idea.createdAt.formatted(date: .abbreviated, time: .omitted))
                        .font(CosmosType.font(11)).foregroundStyle(secondary)
                    if expanded == idea.id {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { ideaActions(idea) }
                            VStack(alignment: .leading, spacing: 0) { ideaActions(idea) }
                        }
                    }
                }
            }
            if !isDeleted {
                Button {
                    expanded = expanded == idea.id ? nil : idea.id
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15))
                        .foregroundStyle(secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("第\(number)条的操作")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(isDeleted ? Cosmos.deletedSurface : Cosmos.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Cosmos.ink.opacity(isDeleted ? 0.04 : 0.06)))
    }

    @ViewBuilder
    private func ideaActions(_ idea: IdeaRecord) -> some View {
        actionButton("编辑") { onEditIdea(idea.id) }
        actionButton("移回画布") { expanded = nil; onMoveToCanvas(idea) }
        actionButton("删除", danger: true) {
            apply { try repository.softDeleteIdea(idea.id) }
            expanded = nil
        }
    }

    @ViewBuilder
    private func recoveryActions(_ idea: IdeaRecord) -> some View {
        actionButton("恢复") { apply { try repository.restoreIdea(idea.id) } }
        actionButton("彻底删除") { purging = idea }
    }

    private func actionButton(_ title: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(CosmosType.font(12)).foregroundStyle(danger ? Cosmos.danger : Cosmos.accessibleInk)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func apply(_ operation: () throws -> Void) {
        do {
            try withAnimation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24), operation)
        } catch { onNotice(error.localizedDescription) }
    }

    private func removeProject() {
        do {
            try repository.deleteProjectKeepingIdeas(project.id)
            onRemoved()
        } catch { onNotice(error.localizedDescription) }
    }

    /// 由用户主动触发，只向系统剪贴板写入纯文本。
    private func copyProject() {
        UIPasteboard.general.string = repository.copyText(for: project)
        onNotice("已复制项目")
    }
}
