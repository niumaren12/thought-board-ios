import SwiftUI

/// 一次操作固定选择和初始日期，保存时仓库再次核对快照。
struct TodoRequest: Identifiable {
    let id = UUID()
    let items: [IdeaRecord]
    let plan: TodoPlan
    var projectID: UUID?
    var seed: String?

    init(_ items: [IdeaRecord], day: Date = .now, slot: DaySlot = .anytime, repeatDays: Int? = nil) {
        self.items = items
        let first = items.first
        plan = TodoPlan(day: TodoPlan.date(first?.plannedDate) ?? day, slot: first?.timeSlot ?? slot,
                        reminder: first?.reminderAt, repeatDays: repeatDays ?? first?.repeatDays)
    }
}

extension DaySlot {
    var tint: Color {
        switch self {
        case .anytime: Cosmos.color(0xF1F0EE)
        case .morning: Cosmos.color(0xFDE9E1)
        case .afternoon: Cosmos.color(0xE3EEFD)
        case .evening: Cosmos.color(0xE9E4FB)
        }
    }
}

struct TodoPage: View {
    let repository: BoardRepository
    let notice: Notice?
    let openMenu: () -> Void
    let switchPage: (BoardPage) -> Void
    let schedule: (TodoRequest) -> Void
    let edit: (UUID) -> Void
    let remove: (IdeaRecord) -> Void
    let onNotice: (String, (() -> Void)?) -> Void
    @Environment(BoardAppearance.self) private var appearance
    @State private var day = Date.now
    @State private var revealed: UUID?
    @State private var picking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var managing = false
    @State private var completedExpanded = false
    @State private var olderExpanded = false
    @State private var hint = ""

    var body: some View {
        let today = TodoPlan.key(appearance.date)
        let all = repository.todos
        let daily = repository.todos(on: day, today: appearance.date)
        let pending = daily.filter { !$0.marked(on: day) }
        let old = all.filter { $0.fixed == nil && !$0.completed && ($0.plannedDate ?? today) < today }
        VStack(spacing: 6) {
            HStack {
                Button { managing = true } label: {
                    Label("固定待办", systemImage: "repeat").font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).frame(minHeight: 44).background(.white, in: Capsule())
                }
                .accessibilityIdentifier("fixed-open")
                .sheet(isPresented: $managing) { FixedTodoList(repository: repository) }
                Spacer()
                RoundControl(icon: "plus", label: "新建待办", size: 44) { schedule(TodoRequest([], day: day)) }
                    .accessibilityIdentifier("todo-add")
                RoundControl(icon: "ellipsis", label: "打开菜单", size: 44, action: openMenu)
            }.padding(.horizontal, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    dates
                    if !hint.isEmpty { Text(hint).font(.subheadline).foregroundStyle(Cosmos.secondary) }
                    week
                    if today == TodoPlan.key(day), !old.isEmpty { folded("以前的", old, expanded: $olderExpanded) }
                    ForEach(DaySlot.allCases, id: \.self) { slot in
                        group(slot, items: pending.filter { $0.timeSlot == slot || ($0.timeSlot == nil && slot == .anytime) })
                    }
                    let done = daily.filter { $0.marked(on: day) }
                    if !done.isEmpty { folded("完成", done, expanded: $completedExpanded) }
                }
                .padding(.horizontal, 22).padding(.bottom, 16)
            }
            if let notice { QuietNotice(text: notice.text, actionLabel: notice.actionLabel, action: notice.action) }
            BoardTabs(page: .todos, switchPage: switchPage)
        }
        .foregroundStyle(Cosmos.ink)
        .onChange(of: "\(TodoPlan.key(day))-\(today)-\(daily.count)-\(pending.count)", initial: true) { _, _ in
            if today != TodoPlan.key(day) || !pending.isEmpty { hint = "" }
            else { hint = appearance.phrase(daily.isEmpty ? .noTodosToday : .todosCleared, changed: true) }
        }
        .onChange(of: day) { _, _ in revealed = nil }
        .onChange(of: today) { previous, _ in
            if TodoPlan.key(day) == previous { day = appearance.date }
        }
    }

    private var dates: some View {
        HStack {
            let isToday = TodoPlan.key(day) == TodoPlan.key(appearance.date)
            Text((isToday ? "今天 · " : "") + day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                .font(.system(size: 30, weight: .bold)).minimumScaleFactor(0.7)
                .accessibilityIdentifier("todo-heading")
            if !isToday {
                Button("回到今天") { day = appearance.date }
                    .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("todo-today")
            }
            Spacer()
            Button { picking = true } label: {
                Text(day.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))) + " ›")
                    .font(.subheadline).frame(minHeight: 44)
            }
            .accessibilityLabel("选择待办日期")
            .accessibilityIdentifier("todo-month")
            .sheet(isPresented: $picking) {
                TodoMonth(repository: repository, today: appearance.date, selection: $day)
                    .presentationDetents([.height(512), .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    /// 按本地日期移动整周，保持星期几不变，不按固定秒数计算。
    private func turnWeek(_ step: Int) {
        guard let next = TodoPlan.calendar.date(byAdding: .day, value: 7 * step, to: day) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { day = next }
    }

    private var week: some View {
        let cal = TodoPlan.calendar
        let first = 1 - cal.component(.weekday, from: day)
        let dates = (0..<7).compactMap { cal.date(byAdding: .day, value: first + $0, to: day) }
        let counts = repository.pendingTodoCounts(on: dates, today: appearance.date)
        return HStack(spacing: 0) {
            ForEach(Array(dates.enumerated()), id: \.offset) { index, date in
                TodoDateButton(date: date, today: appearance.date, selection: day,
                               count: counts[TodoPlan.key(date), default: 0], weekday: index) { day = date }
                    .accessibilityIdentifier("todo-week-\(index)")
            }
        }
        .padding(.horizontal, -4)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 15).onEnded { value in
            let delta = value.translation
            guard abs(delta.width) > 44, abs(delta.width) > abs(delta.height) * 1.4 else { return }
            turnWeek(delta.width < 0 ? 1 : -1)
        })
        .accessibilityAction(named: "上一周") { turnWeek(-1) }
        .accessibilityAction(named: "下一周") { turnWeek(1) }
    }

    @ViewBuilder private func folded(_ title: String, _ entries: [IdeaRecord], expanded: Binding<Bool>) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            HStack {
                Text("\(title) · \(entries.count)").font(.subheadline)
                Spacer()
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已收起")
        .accessibilityIdentifier(title == "完成" ? "todo-done" : "todo-older")
        if expanded.wrappedValue {
            ForEach(entries) { item in row(item) }
        }
    }

    @ViewBuilder private func group(_ slot: DaySlot, items: [IdeaRecord]) -> some View {
        HStack {
            Text("\(slot.label) · \(items.count)").font(.subheadline)
                .padding(.horizontal, 12).frame(minHeight: 30).background(slot.tint, in: Capsule())
            Spacer()
            Button { schedule(TodoRequest([], day: day, slot: slot)) } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Cosmos.color(0x818894))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加\(slot.label)待办")
            .accessibilityIdentifier("todo-add-\(slot.rawValue)")
            // 利用上下原有的 14pt 间距，保留 44pt 命中区和 30pt 的时段行高。
            .padding(.vertical, -7)
        }
        if items.isEmpty {
            Button { schedule(TodoRequest([], day: day, slot: slot)) } label: {
                Text(slot == .evening ? "以你喜欢的方式结束一天" : "安排一件\(slot.label)的事")
                    .font(.subheadline).foregroundStyle(Cosmos.secondary)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Cosmos.line, style: StrokeStyle(dash: [4])))
            }
        } else {
            ForEach(items) { item in row(item) }
        }
    }

    private func row(_ item: IdeaRecord) -> some View {
        let done = item.marked(on: day)
        let readOnly = item.isRoutine && (!item.scheduled(on: day) || TodoPlan.key(day) < TodoPlan.key(appearance.date))
        return VStack(spacing: 2) {
            todoContent(item, done: done, readOnly: readOnly)
            if !item.isRoutine && !done && revealed == item.id {
                HStack(spacing: 18) {
                    Spacer()
                    Button("明天") { postpone(item, .tomorrow) }.accessibilityIdentifier("todo-tomorrow")
                    Button("选日期") { arrange(item) }
                    Menu("更多") { shortcuts(item) }
                    Button { revealed = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("收起顺延选项")
                }.font(.subheadline).tint(Cosmos.secondary)
            }
        }
    }

    /// 横滑时取消同一行的点击，防止露出顺延按钮的同时打开编辑页。
    @ViewBuilder private func todoContent(_ item: IdeaRecord, done: Bool, readOnly: Bool) -> some View {
        let row = todoRow(item, done: done, readOnly: readOnly)
        if item.isRoutine || done {
            row
        } else if #available(iOS 18.0, *) {
            row.gesture(ProjectRowPan(onUpdate: { _ in }, onEnd: { dx in
                if abs(dx) > 40 { revealed = dx < 0 ? item.id : nil }
            }, onCancel: {}))
        } else {
            row.simultaneousGesture(DragGesture(minimumDistance: 22).onEnded { drag in
                let delta = drag.translation
                guard abs(delta.width) > max(40, abs(delta.height) * 1.5) else { return }
                revealed = delta.width < 0 ? item.id : nil
            })
        }
    }

    private func todoRow(_ item: IdeaRecord, done: Bool, readOnly: Bool) -> some View {
        let mark = done ? item.fixed?.marks[TodoPlan.key(day)] : nil
        return HStack(spacing: 8) {
            HStack {
                Image(systemName: item.fixed == nil ? "bubble.left" : "repeat").frame(width: 32, height: 32)
                    .background((mark?.slot ?? item.timeSlot ?? .anytime).tint, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(mark?.text ?? item.text).font(.subheadline.weight(.medium)).lineLimit(readOnly ? nil : 2).strikethrough(done)
                    Text(readOnly ? "固定待办 · 已完成" : subtitle(item)).font(.caption).foregroundStyle(Cosmos.secondary)
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(Rectangle())
                .onTapGesture { if !readOnly { edit(item.id) } }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if !readOnly { edit(item.id) } }
                .disabled(readOnly).accessibilityIdentifier("todo-row")
            Button {
                do {
                    if item.isRoutine { try repository.toggleFixed(item, on: day) }
                    else { try repository.toggleDone(item) }
                }
                catch { onNotice(error.localizedDescription, nil) }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).frame(width: 44, height: 44)
            }.disabled(readOnly).accessibilityLabel(readOnly ? "已完成" : done ? "取消完成" : "标为完成").accessibilityIdentifier("todo-toggle")
        }
        .buttonStyle(.plain).padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 5)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16)).shadow(color: .black.opacity(0.04), radius: 2, y: 1)
        .contextMenu {
            if !item.isRoutine {
                shortcuts(item)
            } else if !readOnly {
                Button("编辑固定待办") { edit(item.id) }
            }
        }
    }

    private func arrange(_ item: IdeaRecord, repeatDays: Int? = nil) {
        revealed = nil
        schedule(TodoRequest([item], repeatDays: repeatDays))
    }

    @ViewBuilder private func shortcuts(_ item: IdeaRecord) -> some View {
        if !item.completed {
            if TodoPlan.calendar.isDate(.now, inSameDayAs: Date.now.addingTimeInterval(3600)) {
                Button("今天晚些时候") { postpone(item, .later) }
            }
            Button("明天") { postpone(item, .tomorrow) }
            Button("后天") { postpone(item, .dayAfter) }
            Button("下周一") { postpone(item, .monday) }
            if item.repeatDays == nil { Button("循环到完成") { arrange(item, repeatDays: 1) } }
        }
        Button("修改安排") { arrange(item) }
        Button("删除", role: .destructive) { remove(item) }
    }

    private func postpone(_ item: IdeaRecord, _ shortcut: TodoPlan.Shortcut) {
        revealed = nil
        do {
            let plan = try TodoPlan.postponed(item, by: shortcut)
            let change = try repository.schedule([item], plan: plan)
            onNotice("已移至 \(TodoPlan.key(plan.day)) · \(plan.slot.label)") {
                do { try repository.undoSchedule(change) }
                catch { onNotice(error.localizedDescription, nil) }
            }
        } catch { onNotice(error.localizedDescription, nil) }
    }

    private func subtitle(_ item: IdeaRecord) -> String {
        if item.isRoutine, let rule = item.fixed { return rule.label }
        if let days = item.repeatDays {
            if item.completed { return "已完成 · 不再重复" }
            let time = item.reminderAt.map { " · " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            return TodoPlan.intervalLabel(days) + " · 直到完成" + time
        }
        var parts = [item.createdAt == item.kindChangedAt ? "待办" : "来自念头"]
        if item.plannedDate != TodoPlan.key(day), let key = item.plannedDate { parts.append(key) }
        if let reminder = item.reminderAt { parts.append(reminder.formatted(date: .omitted, time: .shortened)) }
        return parts.joined(separator: " · ")
    }
}

struct TodoSheet: View {
    let request: TodoRequest
    let repository: BoardRepository
    let close: () -> Void
    let saved: (TodoUndo) -> Void
    @State private var plan: TodoPlan
    @State private var text: String
    @State private var feedback: String?
    @State private var requesting = false
    @State private var customInterval = false

    init(request: TodoRequest, repository: BoardRepository, close: @escaping () -> Void,
         saved: @escaping (TodoUndo) -> Void) {
        self.request = request
        self.repository = repository
        self.close = close
        self.saved = saved
        _plan = State(initialValue: request.plan)
        if let days = request.plan.repeatDays {
            _customInterval = State(initialValue: !Self.presets.contains(days))
        }
        _text = State(initialValue: request.seed ?? "")
    }

    private static let presets = [1, 2, 3, 7, 14]

    private var title: String {
        if request.items.isEmpty { return "新建待办" }
        if request.items.first?.entryKind == .todo { return "修改安排" }
        return "转为待办"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(request.items.count > 1 ? "\(title) · \(request.items.count) 条" : title).font(.headline)
                if request.items.isEmpty {
                    TextField("待办内容", text: $text, axis: .vertical).lineLimit(1...5).padding()
                        .background(Cosmos.canvas, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityIdentifier("todo-text")
                }
                Text("安排在").font(.subheadline).foregroundStyle(Cosmos.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(DaySlot.allCases, id: \.self) { slot in
                            Button {
                                plan.slot = slot
                                if plan.reminder != nil, let preset { plan.reminder = preset }
                            } label: {
                                Text(slot.label).font(.subheadline).padding(.horizontal, 17).frame(minHeight: 44)
                                    .foregroundStyle(plan.slot == slot ? Color.white : Cosmos.ink)
                                    .background(plan.slot == slot ? Cosmos.ink : slot.tint, in: Capsule())
                            }.accessibilityAddTraits(plan.slot == slot ? .isSelected : [])
                            .accessibilityIdentifier("todo-slot-\(slot.rawValue)")
                        }
                    }
                }
                Divider()
                DatePicker(plan.repeatDays == nil ? "日期" : "开始日期", selection: $plan.day, displayedComponents: .date)
                    .onChange(of: plan.day) { _, day in
                        if let time = plan.reminder { plan.reminder = TodoPlan.moving(time, to: day) }
                    }
                repeatOptions
                Toggle("提醒", isOn: Binding(get: { plan.reminder != nil }, set: setReminder))
                    .disabled(requesting).accessibilityIdentifier("todo-reminder")
                if let time = plan.reminder {
                    DatePicker("提醒时间", selection: Binding(get: { plan.reminder ?? time }, set: { plan.reminder = $0 }),
                               displayedComponents: .hourAndMinute)
                }
                if let feedback { Text(feedback).font(.subheadline).foregroundStyle(Cosmos.danger) }
                SavePill(title: title == "转为待办" ? title : "保存待办", disabled: requesting, expands: true, action: save)
                    .accessibilityIdentifier("todo-save")
                Button("取消", action: close).frame(maxWidth: .infinity, minHeight: 44)
            }.padding(22).foregroundStyle(Cosmos.ink)
        }
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .presentationDragIndicator(.visible).presentationDetents([.height(request.items.isEmpty ? 570 : 510), .large])
        .presentationBackground(Cosmos.surface)
        .presentationCornerRadius(28).scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled(plan != request.plan || !text.isEmpty)
    }

    /// 开关只决定重复日期，通知权限仍由下方提醒开关单独控制。
    @ViewBuilder private var repeatOptions: some View {
        Toggle("重复直到完成", isOn: Binding(get: { plan.repeatDays != nil }, set: {
            customInterval = false
            plan.repeatDays = $0 ? 1 : nil
        }))
        .accessibilityIdentifier("todo-until-done")
        if let days = plan.repeatDays {
            HStack {
                Text("重复")
                Spacer()
                Picker("重复间隔", selection: Binding(get: { customInterval ? 0 : days }, set: { value in
                    customInterval = value == 0
                    if value > 0 { plan.repeatDays = value }
                })) {
                    ForEach(Self.presets, id: \.self) { Text(TodoPlan.intervalLabel($0)).tag($0) }
                    Text("自定义间隔").tag(0)
                }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("todo-repeat-frequency")
            }
            if customInterval {
                Stepper("每 \(days) 天", value: Binding(get: { days }, set: { plan.repeatDays = $0 }), in: 1...365)
            }
            Text("只保留这一个待办，勾选完成后停止重复。需要通知时请打开提醒。")
                .font(.footnote).foregroundStyle(Cosmos.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var preset: Date? {
        guard let hour = plan.slot.reminderHour else { return nil }
        return TodoPlan.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: plan.day)
    }

    /// 拒绝通知权限时仍允许不带提醒地保存。
    private func setReminder(_ enabled: Bool) {
        guard enabled else { plan.reminder = nil; feedback = nil; return }
        requesting = true
        Task { @MainActor in
            defer { requesting = false }
            do {
                guard ProcessInfo.processInfo.environment["THOUGHT_BOARD_UI_TEST_STORE"] == nil,
                      try await PhoneReminderCenter().allowed(request: true) else {
                    feedback = "未允许通知，可不设提醒直接保存，或在系统设置中开启通知。"
                    return
                }
                feedback = nil
                plan.reminder = preset ?? TodoPlan.moving(.now.addingTimeInterval(3600), to: plan.day)
            } catch { feedback = "暂时无法开启通知，可先保存待办。" }
        }
    }

    private func save() {
        if plan.repeatDays == nil, let time = plan.reminder, time <= .now {
            feedback = "请选择未来的提醒时间，或关闭提醒。"
            return
        }
        do {
            let undo = try repository.schedule(request.items, plan: plan,
                                               newText: request.items.isEmpty ? text : nil, projectID: request.projectID)
            saved(undo)
        } catch { feedback = error.localizedDescription }
    }
}


/// 周条与月历复用同一日期样式，数量只表示未完成，今天和选中状态分开标记。
private struct TodoDateButton: View {
    let date: Date
    let today: Date
    let selection: Date
    let count: Int
    var weekday: Int? = nil
    let choose: () -> Void

    var body: some View {
        let cal = TodoPlan.calendar
        let selected = cal.isDate(date, inSameDayAs: selection)
        let current = cal.isDate(date, inSameDayAs: today)
        Button(action: choose) {
            VStack(spacing: 3) {
                if let weekday {
                    Text(current ? "今天" : ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][weekday])
                        .font(.caption).foregroundStyle(selected ? .white : Cosmos.secondary)
                }
                Text("\(cal.component(.day, from: date))")
                    .font(.headline).underline(current && !selected)
                    .foregroundStyle(selected ? .white : Cosmos.ink)
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.caption2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(selected ? .white : Cosmos.color(0x365779))
                    .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 17)
                    .background(selected ? Cosmos.color(0x494953) : Cosmos.color(0xDEEBFC), in: Capsule())
                    .opacity(count > 0 ? 1 : 0)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: weekday == nil ? 54 : 77)
            .background(selected ? Cosmos.ink : .clear, in: RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((current ? "今天，" : "") + date.formatted(.dateTime.year().month().day().weekday().locale(Locale(identifier: "zh_CN"))))
        .accessibilityValue("\(count) 项未完成")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 翻月只改变可见月份，点日期才更新列表，关闭时保留原选中日期。
private struct TodoMonth: View {
    let repository: BoardRepository
    let today: Date
    @Binding var selection: Date
    @Environment(\.dismiss) private var dismiss
    @State private var offset = 0

    var body: some View {
        let cal = TodoPlan.calendar
        let start = cal.dateInterval(of: .month, for: selection)?.start ?? selection
        let first = cal.date(byAdding: .month, value: offset, to: start) ?? start
        let days = cal.range(of: .day, in: .month, for: first) ?? 1..<2
        let dates = days.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: first) }
        let counts = repository.pendingTodoCounts(on: dates, today: today)
        VStack(spacing: 8) {
            HStack {
                Text(first.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))))
                    .font(.title3.bold()).accessibilityIdentifier("calendar-month")
                Spacer()
                control("chevron.left", "上一月") { offset -= 1 }
                control("chevron.right", "下一月") { offset += 1 }
                control("xmark", "关闭日历") { dismiss() }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                    ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { label in
                        Text(label).font(.caption).foregroundStyle(Cosmos.secondary)
                    }
                    ForEach(0..<(cal.component(.weekday, from: first) - 1), id: \.self) { _ in
                        Color.clear.frame(height: 1)
                    }
                    ForEach(dates, id: \.self) { date in
                        let key = TodoPlan.key(date)
                        TodoDateButton(date: date, today: today, selection: selection,
                                       count: counts[key, default: 0]) {
                            selection = date
                            dismiss()
                        }
                        .accessibilityIdentifier("calendar-day-\(key)")
                    }
                }
            }
            Divider()
            HStack {
                Text("数字表示当天未完成的待办数").font(.footnote).foregroundStyle(Cosmos.secondary)
                Spacer()
                Button("回到今天") { selection = today; dismiss() }.frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).foregroundStyle(Cosmos.ink)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }
}
