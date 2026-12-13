import SwiftUI

enum BoardPage { case ideas, todos, memos, organize }

/// 页面切换只更新选中状态，语音快记仍由首页统一处理。
struct BoardTabs: View {
    let page: BoardPage
    let switchPage: (BoardPage) -> Void

    var body: some View {
        HStack(spacing: 6) {
            tab("念头", icon: "bubble.left", target: .ideas, id: "tab-ideas")
            tab("待办", icon: "checkmark", target: .todos, id: "tab-todos")
            tab("备忘录", icon: "doc.text", target: .memos, id: "tab-memos")
            tab("整理", icon: "square.grid.2x2", target: .organize, id: "tab-organize")
        }
        .padding(.vertical, 6).padding(.horizontal, 9)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.09), radius: 10, y: 4)
        .padding(.horizontal, 22)
        .padding(.top, 6)
    }

    private func tab(_ name: String, icon: String, target: BoardPage, id: String) -> some View {
        let active = page == target
        return Button {
            if !active { switchPage(target) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: ThemeTokens.Layout.bottomBarIconSize))
                Text(name).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(active ? Color.white : Cosmos.ink)
            .background(active ? Cosmos.ink : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 选择只在当前筛选范围内有效。菜单和快捷语音仍由首页统一处理。
struct OrganizeView: View {
    let repository: BoardRepository
    let notice: Notice?
    let onNotice: (String, (() -> Void)?) -> Void
    let openMenu: () -> Void
    let switchPage: (BoardPage) -> Void

    @Environment(BoardAppearance.self) private var appearance
    @State private var selecting = false
    @State private var filter = OrganizationList.Filter.all
    @State private var selection: [UUID: IdeaRecord] = [:]
    @State private var pickingProject = false
    @State private var scheduling: TodoRequest?
    @State private var preview: MemoPreview?
    @State private var hint = ""
    @ScaledMetric private var heading: CGFloat = 30

    var body: some View {
        TimelineView(.everyMinute) { _ in
            // 分钟刻度会舍去当前秒数。筛选和天数共用同一实际时间，避免刚满一天时少算。
            let now = Date.now
            let list = OrganizationList(ideas: repository.activeIdeas(in: nil), now: now)
            VStack(spacing: 0) {
                if selecting {
                    selectionHeader(list[filter])
                } else {
                    HStack {
                        Text("整理").font(.system(size: heading, weight: .bold))
                        Spacer()
                        RoundControl(icon: "ellipsis", label: "打开菜单", size: 44, action: openMenu)
                    }
                    .padding(.horizontal, 22)
                }
                if let notice {
                    QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action)
                        .padding(.vertical, 6)
                }
                if selecting {
                    batch(list)
                } else {
                    overview(list, now: now)
                    BoardTabs(page: .organize, switchPage: switchPage)
                }
            }
            .padding(.top, 6)
            .foregroundStyle(Cosmos.ink)
            .onChange(of: list[filter]) { _, visible in
                // 同步、换日或跨过七天时，绝不处理已经看不到或内容变过的记录。
                guard !selection.isEmpty else { return }
                let unchanged = visible.filter { selection[$0.id] == $0 }
                if unchanged.count != selection.count {
                    pickingProject = false
                    scheduling = nil
                    preview = nil
                    selection.removeAll()
                    onNotice("列表已变化，请重新选择。", nil)
                }
            }
            .task(id: list.all.count) {
                hint = list.all.isEmpty ? "没有待整理的念头" :
                    appearance.phrase(.organizingBacklog, unfiled: list.all.count, changed: true)
            }
        }
        .sheet(item: $scheduling) { request in
            TodoSheet(request: request, repository: repository, close: { scheduling = nil }) { change in
                finish()
                onNotice("已转为 \(change.after.count) 条待办。") {
                    do { try repository.undoSchedule(change) }
                    catch { onNotice("资料已变化或保存失败，未撤销这批待办。", nil) }
                }
            }
        }
        .sheet(item: $preview) { value in
            MemoMergeSheet(repository: repository, preview: value) { change in
                finish()
                notifyMerge(repository: repository, undo: change, onNotice: onNotice)
            }
        }
        .sheet(isPresented: $pickingProject) {
            IdeaProjectPicker(projects: repository.projects, onClose: { pickingProject = false }) { project in
                try perform(.move(project.id))
            }
        }
    }

    /// 圆环表示待整理在全部有效念头中的占比，空库不显示虚假的进度。
    private func overview(_ list: OrganizationList, now: Date) -> some View {
        let count = list.all.count
        let fraction = CGFloat(count) / CGFloat(max(1, repository.allActiveIdeas.lazy.filter { $0.entryKind == .idea }.count))
        return ScrollView {
            LazyVStack(spacing: 10) {
                ZStack {
                    Circle().stroke(appearance.accent.opacity(0.12), lineWidth: 12)
                    if count > 0 {
                        Circle().trim(from: 0, to: fraction)
                            .stroke(appearance.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 2) {
                        Text("\(count)").font(.title.bold()).monospacedDigit()
                        Text("条待整理").font(.caption).foregroundStyle(Cosmos.secondary)
                    }
                    .minimumScaleFactor(0.65)
                }
                .frame(width: 116, height: 116).padding(.vertical, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(count) 条待整理")
                .accessibilityIdentifier("organize-count")
                Text(hint).font(.subheadline).foregroundStyle(Cosmos.secondary)
                Button { selecting = true } label: {
                    Text("批量整理").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white).background(Cosmos.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .opacity(count == 0 ? 0.5 : 1)
                .accessibilityIdentifier("organize-batch")
                VStack(alignment: .leading, spacing: 3) {
                    Text("放了很久的念头").font(.headline)
                    Text("创建已超过 7 天").font(.caption).foregroundStyle(Cosmos.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                if list.old.isEmpty {
                    Text("暂时没有").font(.subheadline).foregroundStyle(Cosmos.secondary).padding()
                }
                ForEach(Array(list.old.sorted { $0.createdAt < $1.createdAt }.enumerated()), id: \.element.id) { index, item in
                    let days = Int(now.timeIntervalSince(item.createdAt) / 86400)
                    Button { begin(with: item) } label: {
                        IdeaSummary(idea: item, index: index, detail: "放了 \(days) 天")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("organize-old")
                    .accessibilityHint("选择这条念头并进入批量整理")
                    .simultaneousGesture(LongPressGesture().onEnded { _ in begin(with: item) })
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 16)
        }
    }

    private func begin(with item: IdeaRecord) {
        selection = [item.id: item]
        selecting = true
    }

    private func selectionHeader(_ visible: [IdeaRecord]) -> some View {
        let allSelected = !visible.isEmpty && selection.count == visible.count
        return HStack {
            Button(action: finish) {
                Text("取消").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(Cosmos.ink)
            .accessibilityIdentifier("organize-cancel")
            Spacer()
            Text("已选 \(selection.count) 条").font(.headline)
                .accessibilityIdentifier("organize-selected")
            Spacer()
            Button {
                selection.removeAll()
                if !allSelected {
                    for idea in visible { selection[idea.id] = idea }
                }
            } label: {
                Text(allSelected ? "取消全选" : "全选")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(visible.isEmpty)
            .accessibilityIdentifier("organize-all")
        }
        .padding(.horizontal, 22)
    }

    /// 切换筛选清空先前选择，全选只作用于当前分组。
    @ViewBuilder
    private func batch(_ list: OrganizationList) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(OrganizationList.Filter.allCases, id: \.self) { option in
                    Button {
                        if filter != option {
                            selection.removeAll()
                            filter = option
                        }
                    } label: {
                        Text("\(option.rawValue) · \(list[option].count)")
                            .font(.subheadline.weight(filter == option ? .semibold : .regular))
                            .padding(.horizontal, 12).frame(minHeight: 30)
                            .background(filter == option ? Cosmos.color(appearance.palette.colors.tints[0])
                                        : Cosmos.color(0xF1F0EE), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
            .padding(.horizontal, 22)
        }
        ScrollView {
            LazyVStack(spacing: 10) {
                if list[filter].isEmpty {
                    Text("没有符合条件的念头").foregroundStyle(Cosmos.secondary).padding()
                }
                ForEach(Array(list[filter].enumerated()), id: \.element.id) { index, item in
                    let checked = selection[item.id] != nil
                    Button {
                        selection[item.id] = checked ? nil : item
                    } label: {
                        IdeaSummary(idea: item, index: index, selected: checked)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.text)
                    .accessibilityAddTraits(checked ? .isSelected : [])
                    .accessibilityIdentifier("organize-row")
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 8)
        }
        .id(filter)
        if selection.count >= 2 {
            Text("合并后，原念头进回收站，可撤销")
                .font(.caption).foregroundStyle(Cosmos.color(ThemeTokens.Color.secondaryText))
                .padding(.horizontal, 12).frame(minHeight: 30)
                .background(Cosmos.color(appearance.palette.colors.tints[0]), in: Capsule())
                .padding(.bottom, 6)
        }
        HStack(spacing: 0) {
            Button {
                // 不能静默缩小选择范围，哪怕已有一条刚被同步改动。
                let chosen = list[filter].filter { selection[$0.id] == $0 }
                guard !chosen.isEmpty, chosen.count == selection.count else {
                    onNotice("列表已变化，请重新选择。", nil)
                    return
                }
                scheduling = TodoRequest(chosen)
            } label: {
                tool("转待办", icon: "checkmark")
            }
            .accessibilityIdentifier("organize-todos")
            Button {
                do { preview = try MemoPreview(Array(selection.values)) }
                catch { onNotice(error.localizedDescription, nil) }
            } label: {
                tool("合并备忘录", icon: "doc.text")
            }
            .disabled(selection.count < 2)
            .accessibilityIdentifier("organize-merge")
            Button { pickingProject = true } label: {
                tool("归入项目", icon: "folder")
            }
            .accessibilityIdentifier("organize-move")
            Button(role: .destructive) {
                do { try perform(.trash) }
                catch { onNotice(error.localizedDescription, nil) }
            } label: {
                tool("删除", icon: "trash").foregroundStyle(Cosmos.danger)
            }
            .accessibilityIdentifier("organize-trash")
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty)
        .padding(6).background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.09), radius: 10, y: 4)
        .padding(.horizontal, 22)
    }

    private func tool(_ title: String, icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 21))
            Text(title).font(.caption)
        }
        .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
    }

    private func finish() {
        pickingProject = false
        scheduling = nil
        preview = nil
        selection.removeAll()
        filter = .all
        selecting = false
    }

    /// 沿用首页的撤销队列，连续批次分别保留自己的撤销机会。
    private func perform(_ action: BoardRepository.OrganizationAction) throws {
        let undo = try repository.organize(Array(selection.values), action: action)
        finish()
        let message: String
        switch action {
        case .move:
            message = appearance.phrase(.organizingDone, unfiled: repository.activeIdeas(in: nil).filter { $0.entryKind == .idea }.count, changed: true)
        case .trash:
            // 删除不使用调侃语气。省略清空条件，只使用温和的整理完成提示。
            message = "已移入回收站。" + appearance.phrase(.organizingDone, changed: true)
        }
        onNotice(message) { [repository, onNotice] in
            do { try repository.undoOrganization(undo) }
            catch { onNotice("没能撤销这批整理，请检查当前列表。", nil) }
        }
    }
}
