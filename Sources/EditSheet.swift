import SwiftUI

extension Schedule {
    static func suggested(on day: Date) -> Schedule {
        let calendar = Calendar.current
        let now = Date()
        let hour = calendar.isDateInToday(day) ? min(23, calendar.component(.hour, from: now) + 1) : 9
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return try! Schedule(start: start, end: start.addingTimeInterval(3600))
    }
}

struct EditSheet: View {
    @ObservedObject var board: TodoBoard
    let todo: Todo
    let creating: Bool
    let onSave: () -> Void

    let dismiss: () -> Void
    @Environment(\.colorScheme) private var appearance
    @State private var title: String
    @State private var scheduled: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var priority: Priority
    @State private var reminder: Int
    @State private var custom: Date
    @FocusState private var editing: Bool

    init(board: TodoBoard, todo: Todo, creating: Bool, dismiss: @escaping () -> Void, onSave: @escaping () -> Void) {
        self.board = board
        self.todo = todo
        self.creating = creating
        self.dismiss = dismiss
        self.onSave = onSave
        let event = todo.schedule ?? Schedule.suggested(on: board.day)
        _title = State(initialValue: todo.title)
        _scheduled = State(initialValue: todo.schedule != nil)
        _start = State(initialValue: event.start)
        _end = State(initialValue: event.end)
        _priority = State(initialValue: todo.priority)
        _custom = State(initialValue: todo.remindAt ?? Date().addingTimeInterval(3600))
        var selection = -1
        if let time = todo.remindAt {
            let offset = event.start.timeIntervalSince(time) / 60
            selection = todo.schedule != nil && [0, 5, 10, 15, 30, 60].contains(offset) ? Int(offset) : -2
        }
        _reminder = State(initialValue: selection)
    }

    private var reminderDate: Date? {
        if reminder == -1 { return nil }
        if reminder == -2 { return custom }
        return start.addingTimeInterval(-Double(reminder) * 60)
    }

    private var issue: String? {
        if scheduled && end <= start { return "结束时间须晚于开始时间。" }
        if let date = reminderDate, date != todo.remindAt, date <= Date() {
            return "提醒时间已过，请重新选择。"
        }
        return nil
    }

    var body: some View {
        let theme = PanelTheme(dark: appearance == .dark)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text((creating ? "新建" : "编辑") + (scheduled ? "日程" : "待办")).font(.system(size: 19, weight: .semibold))
                Spacer()
                Picker("类型", selection: $scheduled) {
                    Text("待办").tag(false)
                    Text("日程").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 135)
                .onChange(of: scheduled) {
                    if !scheduled && reminder >= 0 {
                        custom = reminderDate ?? start
                        reminder = -2
                    }
                }
            }
            TextField(scheduled ? "会议或日程名称" : "待办名称", text: $title)
                .font(.system(size: 15)).textFieldStyle(.plain)
                .padding(12)
                .background(theme.row, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(editing ? theme.accent.opacity(0.45) : theme.line))
                .focused($editing)
            if scheduled {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                    GridRow {
                        Text("开始")
                        DatePicker("开始时间", selection: Binding(get: { start }, set: { newStart in
                            let duration = max(60, end.timeIntervalSince(start))
                            start = newStart
                            end = newStart.addingTimeInterval(duration)
                        })).labelsHidden()
                    }
                    GridRow {
                        Text("结束")
                        DatePicker("结束时间", selection: $end).labelsHidden()
                    }
                }
                HStack(spacing: 8) {
                    Text("时长").foregroundStyle(theme.muted)
                    ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                        let selected = end.timeIntervalSince(start) == Double(minutes * 60)
                        Button {
                            end = start.addingTimeInterval(Double(minutes * 60))
                        } label: {
                            Text("\(minutes) 分钟")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.vertical, 6).frame(maxWidth: .infinity)
                                .foregroundStyle(selected ? theme.accent : theme.muted)
                                .background(selected ? theme.accentPlate : theme.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
                if let event = try? Schedule(start: start, end: end),
                   let clash = board.conflicts(event, excluding: todo.id, includeDrafts: todo.state == .draft).first {
                    Label("与「\(clash.title)」时间重叠", systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(theme.priority(.high)).lineLimit(3)
                }
            } else {
                Picker("优先级", selection: $priority) {
                    ForEach(Priority.allCases) { value in Text(value.label).tag(value) }
                }.pickerStyle(.segmented)
            }
            Picker("提醒", selection: $reminder) {
                Text("不提醒").tag(-1)
                if scheduled {
                    Text("开始时").tag(0)
                    ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                        Text("提前 \(minutes) 分钟").tag(minutes)
                    }
                }
                Text("指定时间").tag(-2)
            }
            if reminder == -2 {
                DatePicker("提醒时间", selection: $custom)
            }
            if let issue {
                Text(issue).foregroundStyle(theme.priority(.high))
            }
            if let notice = board.notice { Text(notice).font(.caption).foregroundStyle(theme.muted) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(PanelButton()).keyboardShortcut(.cancelAction)
                Button(creating ? "添加" : "保存") {
                    var item = todo
                    item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    item.priority = priority
                    item.remindAt = reminderDate
                    if scheduled {
                        guard let event = try? Schedule(start: start, end: end) else { return }
                        item.schedule = event
                    } else {
                        item.schedule = nil
                    }
                    if board.save(item, creating: creating) {
                        onSave()
                        dismiss()
                    }
                }
                .buttonStyle(PanelButton(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(issue != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(23)
        .frame(width: 464)
        .background(theme.surface.ignoresSafeArea())
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
        .task {
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            editing = true
        }
    }
}
