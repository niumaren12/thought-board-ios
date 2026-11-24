import SwiftUI
import UIKit

struct IdeaEditSheet: View {
    let idea: IdeaRecord
    let projects: [ProjectRecord]
    var onSave: (String, UUID?) throws -> Void
    var onDelete: () throws -> Void
    var onClose: () -> Void

    @State private var text: String
    @State private var selected: UUID?
    @State private var confirmClosing = false
    @State private var feedback: String?
    @State private var showingProjects = false
    @State private var copiedText: String?
    @FocusState private var keyboard: Bool

    init(idea: IdeaRecord, projects: [ProjectRecord], onSave: @escaping (String, UUID?) throws -> Void,
         onDelete: @escaping () throws -> Void, onClose: @escaping () -> Void) {
        self.idea = idea
        self.projects = projects
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose
        _text = State(initialValue: idea.text)
        _selected = State(initialValue: idea.projectID)
    }

    private var dirty: Bool { idea.text != text || idea.projectID != selected }
    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                HStack {
                    Text("这个念头").font(CosmosType.font(22, medium: true))
                    Spacer()
                    SavePill(title: "完成", disabled: blank, action: save)
                }
                Text(idea.createdAt.formatted(date: .abbreviated, time: .omitted) + " · " +
                     (idea.source == .speech ? "语音记录" : "文字记录"))
                    .font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                TextEditor(text: $text)
                    .font(CosmosType.font(18))
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(minHeight: 144)
                    .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 20))
                    .focused($keyboard)
                    .accessibilityLabel("念头原文")
                    .accessibilityIdentifier("idea-editor")
                VStack(alignment: .leading, spacing: 9) {
                    Text("放进一个项目").font(CosmosType.font(13)).foregroundStyle(Cosmos.secondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 7) {
                            ForEach(projects) { project in
                                projectChip(project)
                            }
                        }
                    }.scrollIndicators(.hidden)
                    if projects.count > 4 {
                        Button("更多项目") { showingProjects.toggle() }
                            .font(CosmosType.font(13))
                        if showingProjects {
                            ForEach(projects) { project in projectChip(project) }
                        }
                    }
                    Text(selectionLabel).font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                        .accessibilityValue(selectionLabel)
                }
                if let feedback { Text(feedback).font(CosmosType.font(13)).foregroundStyle(Cosmos.danger) }
                if blank { Text("写一点内容再保存").font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary) }
                Button {
                    UIPasteboard.general.string = text
                    copiedText = text
                } label: {
                    let copied = copiedText == text
                    Label(copied ? "已复制念头" : "复制念头", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(CosmosType.font(14)).foregroundStyle(Cosmos.accessibleInk).frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(blank)
                    .accessibilityIdentifier("copy-idea")
                Button {
                    do { try onDelete() } catch { feedback = error.localizedDescription }
                } label: {
                    Label("删除念头", systemImage: "trash").font(CosmosType.font(14))
                        .foregroundStyle(Cosmos.danger).frame(minHeight: 44)
                }.buttonStyle(.plain)
                if dirty {
                    Button("关闭编辑") { confirmClosing = true }.font(CosmosType.font(13))
                        .frame(minHeight: 44)
                }
            }
            .foregroundStyle(Cosmos.ink)
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.height(582), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
        .interactiveDismissDisabled(dirty)
        .confirmationDialog("保存这个念头的修改？", isPresented: $confirmClosing, titleVisibility: .visible) {
            if !blank { Button("保存修改", action: save) }
            Button("放弃修改", role: .destructive, action: onClose)
            Button("继续编辑", role: .cancel) {}
        }
    }

    private var selectionLabel: String {
        let name = projects.first { $0.id == selected }?.name
        return name.map { "将归入「\($0)」" } ?? "留在画布"
    }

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
            .frame(minHeight: 44)
            .background(Cosmos.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(chosen ? Cosmos.accent.opacity(0.45) : Cosmos.line))
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// 只在你点完成后提交正文和归属。
    private func save() {
        guard !blank else { return }
        do { try onSave(text, selected) } catch { feedback = error.localizedDescription }
    }
}

struct ProjectEditSheet: View {
    let project: ProjectRecord?
    let count: Int
    let existingNames: [String]
    let deletedCount: Int
    var onSave: (String, String) throws -> Void
    var onClose: () -> Void
    var onDelete: (() throws -> Void)?
    @State private var name: String
    @State private var selectedColor: String
    @State private var confirmClosing = false
    @State private var confirmingRemoval = false
    @State private var showingRecoveryRequirement = false
    @State private var feedback: String?
    @FocusState private var focusName: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(project: ProjectRecord?, count: Int, existingNames: [String], deletedCount: Int,
         onSave: @escaping (String, String) throws -> Void, onClose: @escaping () -> Void,
         onDelete: (() throws -> Void)?) {
        self.project = project
        self.count = count
        self.existingNames = existingNames
        self.deletedCount = deletedCount
        self.onSave = onSave
        self.onClose = onClose
        self.onDelete = onDelete
        _name = State(initialValue: project?.name ?? "")
        _selectedColor = State(initialValue: project?.colorToken ?? "clay")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var dirty: Bool { name != (project?.name ?? "") || selectedColor != (project?.colorToken ?? "clay") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(project == nil ? "新建项目" : "编辑项目").font(CosmosType.font(22, medium: true))
                    Spacer()
                    RoundControl(icon: "xmark", label: "关闭") {
                        if dirty { confirmClosing = true } else { onClose() }
                    }
                }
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
                    Text("星体颜色").font(CosmosType.font(13)).foregroundStyle(Cosmos.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 50), spacing: 8)], alignment: .leading) {
                        ForEach(Cosmos.palette + (selectedColor == "sand" ? ["sand"] : []), id: \.self, content: swatch)
                    }
                }
                VStack(spacing: 6) {
                    VStack(spacing: 5) {
                        Text(trimmed.isEmpty ? "项目" : trimmed)
                            .font(CosmosType.font(15)).multilineTextAlignment(.center).lineLimit(2)
                        Text(count.formatted()).font(CosmosType.font(12)).monospacedDigit()
                    }
                    .padding(.horizontal, 12)
                    .foregroundStyle(Cosmos.planetInk(selectedColor))
                    .frame(width: 103, height: 103)
                    .background(Cosmos.planet(selectedColor, increased: contrast == .increased), in: Circle())
                    .accessibilityElement(children: .combine)
                    Text("取个短名，让它轻轻停住。")
                        .font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                }
                .frame(maxWidth: .infinity)
                if let feedback { Text(feedback).font(CosmosType.font(13)).foregroundStyle(Cosmos.danger) }
                SavePill(title: project == nil ? "保存项目" : "保存修改", disabled: trimmed.isEmpty,
                         expands: true, action: save)
                .accessibilityIdentifier("save-project")
                if let project, let onDelete {
                    removalButton(for: project, action: onDelete)
                }
            }
            .foregroundStyle(Cosmos.ink)
            .padding(22)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.height(650), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
        .interactiveDismissDisabled(dirty)
        .confirmationDialog("保存项目修改？", isPresented: $confirmClosing, titleVisibility: .visible) {
            if !trimmed.isEmpty { Button("保存修改", action: save) }
            Button("放弃修改", role: .destructive, action: onClose)
            Button("继续编辑", role: .cancel) {}
        }
    }

    /// 项目有软删除记录时先返回项目管理；其他情况才允许确认删除。
    private func removalButton(for project: ProjectRecord, action: @escaping () throws -> Void) -> some View {
        Button {
            if deletedCount == 0 { confirmingRemoval = true }
            else { showingRecoveryRequirement = true }
        } label: {
            Label("删除项目", systemImage: "trash").font(CosmosType.font(14))
                .foregroundStyle(Cosmos.danger).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("delete-project")
        .alert("删除「\(project.name)」？", isPresented: $confirmingRemoval) {
            Button("删除项目", role: .destructive) {
                do { try action() } catch { feedback = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("\(count) 个念头会移回画布，不会被删除。")
        }
        .alert("请先处理已删除念头", isPresented: $showingRecoveryRequirement) {
            Button("回到项目", action: onClose)
            Button("取消", role: .cancel) {}
        } message: {
            Text("这个项目还有 \(deletedCount) 个已删除念头，请先恢复或彻底删除后再删除项目。")
        }
    }

    private func swatch(_ token: String) -> some View {
        let chosen = token == selectedColor
        let label = ["terracotta": "陶土", "softTerracotta": "浅陶土", "clay": "黏土",
                     "taupe": "灰褐", "sage": "鼠尾草", "slate": "石板蓝", "sand": "沙色"][token] ?? "颜色"
        return Button { selectedColor = token } label: {
            Circle().fill(Cosmos.planet(token, increased: contrast == .increased))
                .frame(width: 38, height: 38)
                .overlay {
                    if chosen {
                        Circle().stroke(Cosmos.accent, lineWidth: 1).padding(-4)
                        Image(systemName: "checkmark").font(.system(size: 12))
                            .foregroundStyle(Cosmos.planetInk(token))
                    }
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(label).accessibilityAddTraits(chosen ? .isSelected : [])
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
    case close, openIdea(UUID), openProject(UUID), newProject, export, about
}

struct LocalMenuSheet: View {
    let repository: BoardRepository
    @Binding var driftEnabled: Bool
    let action: (LocalMenuAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsUnassigned = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text("我的小宇宙").font(CosmosType.font(22, medium: true))
                    Spacer()
                    RoundControl(icon: "xmark", label: "关闭") { action(.close) }
                }
                Text("只在这台 iPhone，慢慢收集。")
                    .font(CosmosType.font(13)).foregroundStyle(contrast == .increased ? Cosmos.accessibleInk : Cosmos.secondary)
                unassignedSection
                Divider().overlay(Cosmos.line)
                ForEach(repository.projects) { project in
                    Button { action(.openProject(project.id)) } label: {
                        HStack {
                            Circle().fill(Cosmos.planet(project.colorToken)).frame(width: 30, height: 30)
                            Text(project.name)
                            Spacer()
                            Text(repository.activeIdeas(in: project.id).count.formatted()).monospacedDigit()
                                .foregroundStyle(Cosmos.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityLabel("\(project.name)，\(repository.activeIdeas(in: project.id).count) 个念头")
                }
                Button { action(.newProject) } label: {
                    Label("新建项目", systemImage: "plus").foregroundStyle(Cosmos.accent).frame(minHeight: 44)
                }.accessibilityIdentifier("new-project")
                Divider().overlay(Cosmos.line)
                Text("本机设置").font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                menuRow("本机数据导出") { action(.export) }
                Toggle("轻柔漂浮", isOn: Binding(get: { driftEnabled && !reduceMotion }, set: { driftEnabled = $0 }))
                    .disabled(reduceMotion).tint(Cosmos.accent).frame(minHeight: 44)
                if reduceMotion {
                    Text("已遵循系统减少动态效果")
                        .font(CosmosType.font(12)).foregroundStyle(Cosmos.secondary)
                }
                menuRow("关于") { action(.about) }
            }
            .buttonStyle(.plain)
            .font(CosmosType.font(15))
            .foregroundStyle(Cosmos.ink)
            .padding(22)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Cosmos.surface)
    }

    /// 复用菜单原有入口浏览全部未归类念头，首屏放不下的记录也能直接打开。
    private var unassignedSection: some View {
        let ideas = repository.unassigned
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if ideas.isEmpty { action(.close) } else { showsUnassigned.toggle() }
            } label: {
                HStack {
                    Ellipse().stroke(Cosmos.secondary).frame(width: 15, height: 10)
                    Text("未归类念头")
                    Spacer()
                    Text(ideas.count.formatted()).monospacedDigit().foregroundStyle(Cosmos.secondary)
                }
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityIdentifier("open-unassigned")
            .accessibilityValue(showsUnassigned ? "已展开" : "已收起")
            if showsUnassigned {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ideas) { item in
                        Button { action(.openIdea(item.id)) } label: {
                            Text(item.text)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 14)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("未归类念头，\(item.text)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("unassigned-ideas")
            }
        }
    }

    private func menuRow(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Cosmos.secondary)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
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
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(CosmosType.font(14, medium: true))
                .foregroundStyle(Cosmos.surface)
                .padding(.horizontal, 17)
                .frame(maxWidth: expands ? .infinity : nil, minHeight: expands ? 54 : 44)
                .background(contrast == .increased ? Cosmos.accessibleAccent : Cosmos.accent, in: Capsule())
                .opacity(disabled ? 0.50 : 1)
        }.buttonStyle(.plain).disabled(disabled)
    }
}
