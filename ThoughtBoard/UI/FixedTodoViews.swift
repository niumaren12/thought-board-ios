import SwiftUI

/// 启用开关只控制将来的安排，提醒可在编辑页单独关闭。
struct FixedTodoList: View {
    let repository: BoardRepository
    @Environment(\.dismiss) private var dismiss
    @Environment(BoardAppearance.self) private var appearance
    @State private var editing: Request?
    @State private var error: String?

    private struct Request: Identifiable {
        let id = UUID()
        let original: IdeaRecord?
    }

    var body: some View {
        let items = repository.fixedTodos
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                RoundControl(icon: "chevron.left", label: "返回待办", size: 44) { dismiss() }
                    .accessibilityIdentifier("fixed-close")
                Spacer()
                RoundControl(icon: "plus", label: "新增固定待办", size: 44) { editing = Request(original: nil) }
                    .accessibilityIdentifier("fixed-add")
            }
            Text("固定待办").font(.largeTitle.bold())
            ScrollView {
                LazyVStack(spacing: 12) {
                    if items.isEmpty {
                        Button { editing = Request(original: nil) } label: {
                            Label("添加第一个固定待办", systemImage: "plus")
                                .frame(maxWidth: .infinity, minHeight: 78)
                                .background(.white, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                    ForEach(items) { item in
                        if let rule = item.fixed { card(item, rule) }
                    }
                    Text("关闭后暂停安排和提醒，保留完成记录。")
                        .font(.subheadline).foregroundStyle(Cosmos.secondary).padding(.vertical, 8)
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 22)
        .background(appearance.background.ignoresSafeArea()).foregroundStyle(Cosmos.ink).tint(Cosmos.ink)
        .alert("未能更改", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
        .sheet(item: $editing) { request in
            FixedTodoEditor(repository: repository, original: request.original)
        }
    }

    private func card(_ item: IdeaRecord, _ rule: FixedSchedule) -> some View {
        HStack(spacing: 10) {
            Button { editing = Request(original: item) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "repeat").frame(width: 40, height: 40)
                        .background((item.timeSlot ?? .anytime).tint, in: Circle())
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.text).font(.headline).lineLimit(2)
                        Text((rule.enabled ? "" : "已暂停 · ") + rule.label)
                            .font(.subheadline).foregroundStyle(Cosmos.secondary)
                    }
                    Spacer(minLength: 0)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("fixed-row")
            Toggle("启用" + item.text, isOn: Binding(get: { rule.enabled }, set: { enabled in
                do { try repository.setFixedEnabled(item, enabled) }
                catch { self.error = error.localizedDescription }
            })).labelsHidden().accessibilityIdentifier("fixed-enabled")
        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct FixedTodoEditor: View {
    let repository: BoardRepository
    let original: IdeaRecord?
    @Environment(\.dismiss) private var dismiss
    @Environment(BoardAppearance.self) private var appearance
    @State private var name: String
    @State private var rule: FixedSchedule
    @State private var slot: DaySlot
    @State private var start: Date
    @State private var deleting = false
    @State private var feedback: String?
    @State private var requesting = false

    init(repository: BoardRepository, original: IdeaRecord?) {
        self.repository = repository
        self.original = original
        let day = TodoPlan.date(original?.plannedDate) ?? .now
        let cal = TodoPlan.calendar
        let pattern = FixedPattern(weekdays: [(cal.component(.weekday, from: day) + 5) % 7 + 1],
                                   monthDay: cal.component(.day, from: day))
        _start = State(initialValue: day)
        _name = State(initialValue: original?.text ?? "")
        _rule = State(initialValue: original?.fixed ?? FixedSchedule(pattern: pattern))
        _slot = State(initialValue: original?.timeSlot ?? .anytime)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                RoundControl(icon: "chevron.left", label: "取消编辑", size: 44) { dismiss() }
                Spacer()
                if let original {
                    Button { deleting = true } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                            .foregroundStyle(Cosmos.danger).background(.white, in: Circle())
                    }
                    .accessibilityLabel("删除固定待办").accessibilityIdentifier("fixed-delete")
                    .alert("删除固定待办？", isPresented: $deleting) {
                        Button("取消", role: .cancel) {}
                        Button("删除", role: .destructive) {
                            do { try repository.deleteFixed(original); dismiss() }
                            catch { feedback = error.localizedDescription }
                        }
                    } message: { Text("后续安排和提醒会停止，已经完成的记录会保留。") }
                }
            }
            Text(original == nil ? "新增固定待办" : "编辑固定待办").font(.title.bold())
            ScrollView {
                VStack(spacing: 16) {
                    TextField("要定期做什么？", text: $name)
                        .accessibilityLabel("待办名称").accessibilityIdentifier("fixed-name")
                        .font(.title3.weight(.medium)).padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    VStack(spacing: 12) {
                        HStack {
                            Text("重复")
                            Spacer()
                            Picker("重复", selection: $rule.pattern.frequency) {
                                ForEach(FixedFrequency.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.menu).accessibilityIdentifier("fixed-frequency")
                        }
                        frequencyOptions
                        Divider()
                        DatePicker("开始日期", selection: $start, displayedComponents: .date)
                        Picker("时段", selection: $slot) {
                            ForEach(DaySlot.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    VStack(spacing: 12) {
                        Toggle("提醒", isOn: Binding(get: { rule.minute != nil }, set: setReminder))
                            .disabled(requesting).accessibilityIdentifier("fixed-reminder")
                        if let minute = rule.minute {
                            DatePicker("提醒时间", selection: time(minute), displayedComponents: .hourAndMinute)
                        }
                    }
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    if !rule.enabled { Text("当前已暂停，保存后可在列表中开启。").font(.subheadline) }
                }
            }.scrollDismissesKeyboard(.interactively)
            if let feedback { Text(feedback).font(.subheadline).foregroundStyle(Cosmos.danger) }
            SavePill(title: "保存", disabled: requesting || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                     !rule.pattern.valid, expands: true, action: save)
                .accessibilityIdentifier("fixed-save")
        }
        .padding(22).background(appearance.background.ignoresSafeArea())
        .foregroundStyle(Cosmos.ink).tint(Cosmos.ink)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var frequencyOptions: some View {
        switch rule.pattern.frequency {
        case .weekly:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(1...7, id: \.self) { index in
                        let selected = rule.pattern.weekdays.contains(index)
                        let name = FixedPattern.names[index - 1]
                        Button {
                            if selected { rule.pattern.weekdays.remove(index) }
                            else { rule.pattern.weekdays.insert(index) }
                        } label: {
                            Text(name).frame(width: 36, height: 36)
                                .foregroundStyle(selected ? .white : Cosmos.ink)
                                .background(selected ? Cosmos.ink : DaySlot.anytime.tint, in: Circle())
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("星期" + name).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }.padding(.horizontal, -6)
            if rule.pattern.weekdays.isEmpty { Text("至少选一天").font(.caption).foregroundStyle(Cosmos.danger) }
        case .monthly:
            Stepper("每月 \(rule.pattern.monthDay) 日", value: $rule.pattern.monthDay, in: 1...31)
            if rule.pattern.monthDay > 28 { Text("遇到短月，安排在当月最后一天。").font(.caption) }
        case .interval:
            Stepper("每 \(rule.pattern.interval) 天", value: $rule.pattern.interval, in: 1...365)
        case .weekdays: Text("每周一至周五").font(.caption)
        case .daily: EmptyView()
        }
    }

    private func time(_ minute: Int) -> Binding<Date> {
        let cal = TodoPlan.calendar
        return Binding(get: {
            cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: start) ?? start
        }, set: { rule.minute = cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) })
    }

    private func setReminder(_ value: Bool) {
        feedback = nil
        guard value else { rule.minute = nil; return }
        requesting = true
        Task { @MainActor in
            defer { requesting = false }
            do {
                guard ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"] == nil,
                      try await PhoneReminderCenter().allowed(request: true) else {
                    feedback = "未允许通知，可先保存固定待办，或到系统设置开启通知。"
                    return
                }
                rule.minute = (slot.reminderHour ?? 9) * 60
            } catch { feedback = "暂时无法开启通知，可先保存固定待办。" }
        }
    }

    private func save() {
        do {
            try repository.saveFixed(original, text: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                     start: start, slot: slot, settings: rule)
            dismiss()
        } catch { feedback = error.localizedDescription }
    }
}
