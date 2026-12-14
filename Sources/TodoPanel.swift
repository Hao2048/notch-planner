import SwiftUI

enum PanelSheet {
    case batch
    case edit(Todo, creating: Bool)
}

struct TodoPanelView: View {
    @ObservedObject var board: TodoBoard
    @Environment(\.colorScheme) private var appearance
    @Binding var quickTitle: String
    @Binding var sheet: PanelSheet?
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredID: UUID?
    @Environment(\.accessibilityShowButtonShapes) private var showAllControls
    @State private var calendarOpen = false
    @FocusState private var entryFocused: Bool

    private var theme: PanelTheme { PanelTheme(dark: appearance == .dark) }

    var body: some View {
        Group {
            if let mode = sheet {
                switch mode {
                case .batch:
                    BatchSheet(board: board, dismiss: { sheet = nil })
                        .padding(.vertical, 10)
                case let .edit(todo, creating):
                    EditSheet(board: board, todo: todo, creating: creating, dismiss: { sheet = nil }) {
                        if creating { quickTitle = "" }
                    }
                }
            } else {
                planner
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.surface)
        .onReceive(NotificationCenter.default.publisher(for: .hidePlanner)) { _ in
            calendarOpen = false
            entryFocused = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPlanner)) { _ in
            if sheet == nil { entryFocused = true }
        }
    }

    private var planner: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if board.section == .active {
                        dateTitle
                        if !Calendar.current.isDateInToday(board.day) {
                            Button("今天") { board.show(Date()) }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(theme.accent.opacity(0.12), in: Capsule())
                        }
                    } else {
                        heading(board.section.label, count: board.visibleTodos.count)
                    }
                    Spacer(minLength: 4)
                    toolbar
                }
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 12)
                if !board.hotkeyAvailable {
                    Text("快捷键已被占用，请点击灵动岛展开。")
                        .font(.caption).foregroundStyle(theme.muted).padding(.bottom, 8)
                }
                if board.section == .active { weekPicker }
            }
            .background(theme.header)
            theme.line.frame(height: 0.5).padding(.horizontal, 24)
            content.id(board.section)
            if let notice = board.notice {
                HStack {
                    Image(systemName: "exclamationmark.circle")
                    Text(notice)
                    Spacer()
                    Button("关闭") { board.notice = nil }
                }
                .foregroundStyle(theme.priority(.high))
                .padding(12)
            } else if let deleted = board.deleted {
                HStack {
                    Text("已删除「\(deleted.title)」").lineLimit(1)
                    Spacer()
                    Button("撤销删除") { board.undoDelete() }
                    icon("xmark", "关闭提示") { board.dismissUndo() }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 7)
                .background(theme.accentPlate)
            }
            if board.section == .draft && !board.visibleTodos.isEmpty {
                let ids = Set(board.visibleTodos.map(\.id))
                HStack {
                    Text("点击标题可修改内容和时间").foregroundStyle(theme.muted)
                    Spacer()
                    Button("确认加入 \(ids.count) 项") {
                        board.dismissUndo()
                        board.approveDrafts(ids)
                    }
                    .buttonStyle(PanelButton(primary: true))
                }
                .padding(16)
            } else {
                quickEntry
            }
        }
        .frame(minWidth: 485, minHeight: 460)
        .background(theme.surface.ignoresSafeArea())
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(TodoState.allCases, id: \.self) { section in
                let selected = section == board.section
                let count = board.count(section)
                Button { board.section = section } label: {
                    HStack(spacing: 4) {
                        Text(section.label)
                        if section == .draft && count > 0 {
                            Text(String(count)).font(.caption.bold()).foregroundStyle(theme.accent)
                        }
                    }
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.ink : theme.muted)
                    .padding(.horizontal, 13)
                    .frame(height: 28)
                    .background {
                        if selected {
                            Capsule(style: .circular).fill(theme.dark ? theme.ink.opacity(0.16) : theme.row)
                                .shadow(color: .black.opacity(0.09), radius: 3, y: 1)
                                .overlay(Capsule(style: .circular).strokeBorder(theme.line, lineWidth: 0.5))
                                .matchedGeometryEffect(id: "section", in: selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(theme.ink.opacity(0.055), in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: board.section)
    }

    private var dateTitle: some View {
        let calendar = Calendar.current
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: board.day) - 1]
        let year = calendar.component(.year, from: board.day)
        return Button { calendarOpen.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(board.day.shortDay)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(year == calendar.component(.year, from: Date()) ? "周" + weekday : String(year))
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.muted)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(theme.muted)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("跳到指定日期")
        .popover(isPresented: $calendarOpen) {
            DatePicker("选择日期", selection: Binding(get: { board.day }, set: {
                board.show($0)
                calendarOpen = false
            }), displayedComponents: .date)
            .labelsHidden().datePickerStyle(.graphical).padding(12)
        }
    }

    private var weekPicker: some View {
        let offset = (Calendar.current.component(.weekday, from: board.day) + 5) % 7
        let monday = board.day.addingDays(-offset)
        return HStack(spacing: 2) {
            icon("chevron.left", "上一周") { board.show(board.day.addingDays(-7)) }
            ForEach(0..<7) { index in
                dayButton(monday.addingDays(index), index: index)
            }
            icon("chevron.right", "下一周") { board.show(board.day.addingDays(7)) }
        }
        .padding(.horizontal, 15).padding(.bottom, 10)
    }

    private func dayButton(_ date: Date, index: Int) -> some View {
        let calendar = Calendar.current
        let selected = calendar.isDate(date, inSameDayAs: board.day)
        let today = calendar.isDateInToday(date)
        let hasEvent = board.todos.contains { $0.state == .active && $0.schedule?.covers(date) == true }
        return Button { board.show(date) } label: {
            VStack(spacing: 4) {
                Text(["一","二","三","四","五","六","日"][index])
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(today ? theme.calendar : theme.muted)
                Text(String(calendar.component(.day, from: date)))
                    .font(.system(size: 16, weight: selected || today ? .bold : .medium, design: .rounded))
                    .foregroundStyle(selected ? Color.black : (today ? theme.calendar : theme.ink))
                    .frame(width: 35, height: 35)
                    .background {
                        if selected {
                            Circle().fill(today ? theme.calendar : theme.ink)
                                .matchedGeometryEffect(id: "day", in: selection)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: board.day)
                Circle().fill(theme.calendar).frame(width: 4, height: 4).opacity(hasEvent ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.shortDay + (today ? "，今天" : "") + (hasEvent ? "，有日程" : ""))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var content: some View {
        let active = board.section == .active
        let events = active ? board.events : []
        let tasks = active ? board.tasks : []
        let history = active ? [] : board.visibleTodos
        if events.isEmpty && tasks.isEmpty && history.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if active {
                        HStack {
                            sectionTitle("日程", icon: "calendar", count: events.count, color: theme.calendar)
                            Spacer()
                            Button { newSchedule() } label: {
                                Label("新建日程", systemImage: "plus")
                                    .foregroundStyle(theme.accent)
                                    .font(.system(size: 13, weight: .medium))
                                    .frame(height: 27)
                            }
                            .buttonStyle(.plain).keyboardShortcut("n")
                        }
                        .padding(.bottom, 5)
                        .id(IslandMode.meetings)
                        if events.isEmpty {
                            Text("这天还没有日程").foregroundStyle(theme.muted)
                                .padding(.leading, 28).padding(.vertical, 8)
                        }
                        ForEach(events) { item in row(item) }
                        HStack {
                            sectionTitle("待办", icon: "checklist", count: tasks.count, color: theme.reminders)
                            Spacer()
                            if tasks.count > 1 {
                                Label("按优先级", systemImage: "arrow.down")
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                        }
                        .padding(.top, 22)
                        .padding(.bottom, 7)
                        .id(IslandMode.tasks)
                        if tasks.isEmpty {
                            Text("暂无待办").foregroundStyle(theme.muted).padding(.leading, 28).padding(.vertical, 8)
                        }
                        ForEach(tasks) { item in row(item) }
                    } else {
                        ForEach(history) { item in row(item) }
                    }
                }
                .padding(.horizontal, 26).padding(.vertical, 16)
            }
            .id(board.section == .active ? board.day : Date.distantPast)
        }
    }

    private var emptyState: some View {
        let active = board.section == .active
        let draft = board.section == .draft
        let day = Calendar.current.isDateInToday(board.day) ? "今天" : board.day.shortDay
        return VStack(spacing: 0) {
            CalendarMark(theme: theme, symbol: draft ? "arrow.down" : "checkmark")
            Text(active ? day + "还没有安排" : (draft ? "没有待审核的事项" : "还没有完成的事项"))
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, 14)
            if active {
                Button { newSchedule() } label: {
                    Label("新建日程", systemImage: "plus")
                }
                .buttonStyle(PanelButton(primary: true)).keyboardShortcut("n")
                .padding(.top, 15)
            } else if draft {
                Text("批量导入后，你可以在这里逐条修改或删除。")
                    .foregroundStyle(theme.muted).padding(.top, 8)
                Button("导入清单") { sheet = .batch }
                    .buttonStyle(PanelButton(primary: true)).padding(.top, 16)
            } else {
                Text("勾选完成的日程和待办会显示在这里。")
                    .foregroundStyle(theme.muted).padding(.top, 8)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionTitle(_ name: String, icon: String, count: Int, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color).frame(width: 20)
            Text(name).font(.system(size: 16, weight: .semibold))
            Text(String(count)).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(color)
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func heading(_ name: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 16, weight: .semibold))
            if count > 0 {
                Text(String(count)).font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.muted)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func eventTime(_ event: Schedule) -> some View {
        let overnight = !Calendar.current.isDate(event.start, inSameDayAs: event.end)
        return VStack(alignment: .leading, spacing: 3) {
            if board.section != .active || overnight {
                Text(overnight ? event.start.shortDay + " – " + event.end.shortDay : event.start.shortDay)
                    .font(.caption).foregroundStyle(theme.muted)
            }
            HStack(spacing: 5) {
                Text(event.start.clockTime).foregroundStyle(theme.ink)
                Text("–")
                Text(event.end.clockTime)
            }
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .monospacedDigit().foregroundStyle(theme.muted)
        }
        .frame(width: 100, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: Todo) -> some View {
        let event = item.schedule
        let completed = item.state == .done
        let hovered = hoveredID == item.id
        return HStack(spacing: 10) {
            if item.state != .draft {
                Button { board.toggle(item.id) } label: {
                    Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(completed ? theme.accent : theme.muted.opacity(0.85))
                        .frame(width: 22, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((completed ? "恢复 " : "完成 ") + item.title)
            }
            Button { sheet = .edit(item, creating: false) } label: {
                HStack(spacing: 11) {
                    if let event {
                        eventTime(event)
                        Capsule().fill(theme.calendar.opacity(0.82)).frame(width: 3, height: 26)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(completed ? theme.muted : theme.ink)
                            .strikethrough(completed)
                            .fixedSize(horizontal: false, vertical: true)
                        if let event, !completed { eventInfo(event, item: item) }
                        if let reminder = item.remindAt, !completed {
                            Label(reminder.shortDay + " " + reminder.clockTime, systemImage: "bell")
                                .font(.caption).foregroundStyle(theme.muted)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("编辑名称、时间和提醒")
            if event == nil && !completed {
                Menu {
                    ForEach(Priority.allCases) { priority in
                        Button(priority.label + "优先级") { board.updatePriority(priority, for: item.id) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "flag.fill")
                        Text(item.priority.label)
                    }.font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().tint(theme.priority(item.priority))
                .help("调整优先级").accessibilityLabel("优先级" + item.priority.label)
            }
            icon("trash", "删除 " + item.title) { board.delete(item.id) }
                .opacity(hovered || item.state == .draft || showAllControls ? 1 : 0)
                .allowsHitTesting(hovered || item.state == .draft || showAllControls)
        }
        .padding(.vertical, event == nil ? 6 : 9)
        .padding(.horizontal, 7)
        .background(hovered ? theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .bottom) { theme.line.frame(height: 0.5).padding(.leading, 38).opacity(hovered ? 0 : 0.74) }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredID = item.id }
            else if hovered { hoveredID = nil }
        }
        .contextMenu {
            Button("编辑") { sheet = .edit(item, creating: false) }
            Button("删除", role: .destructive) { board.delete(item.id) }
        }
        .padding(.horizontal, -7)
    }

    @ViewBuilder
    private func eventInfo(_ event: Schedule, item: Todo) -> some View {
        if let clash = board.conflicts(event, excluding: item.id, includeDrafts: item.state == .draft).first {
            Text("与「\(clash.title)」时间重叠")
                .font(.caption).foregroundStyle(theme.priority(.high)).lineLimit(2)
        }
        if item.state == .active {
            TimelineView(.everyMinute) { _ in
                let now = Date()
                if now >= event.end {
                    Text("已结束").font(.caption).foregroundStyle(theme.muted)
                } else if now >= event.start {
                    Text("进行中").font(.caption.weight(.semibold)).foregroundStyle(theme.accent)
                } else if event.start.timeIntervalSince(now) <= 3600 {
                    Text("\(Int(ceil(event.start.timeIntervalSince(now) / 60))) 分钟后开始")
                        .font(.caption).foregroundStyle(theme.accent)
                }
            }
        }
    }

    private func icon(_ name: String, _ hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
                .foregroundStyle(theme.muted)
        }
        .buttonStyle(.plain)
        .help(hint)
        .accessibilityLabel(hint)
    }

    private var quickEntry: some View {
        let empty = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 11) {
            Button { newSchedule() } label: {
                Image(systemName: "calendar.badge.plus").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.calendar).frame(width: 23, height: 33)
            }.buttonStyle(.plain).help("新建日程  ⌘N").accessibilityLabel("新建日程")
            TextField("", text: $quickTitle, prompt: Text("新待办，或输入「14:00-15:00 周会」").foregroundColor(theme.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($entryFocused)
                .task {
                    // Wait for the borderless panel to become key and attach the field editor.
                    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                    if sheet == nil && !calendarOpen { entryFocused = true }
                }
                .onSubmit(addQuick)
                .accessibilityLabel("快速添加待办或日程")
            Button(action: addQuick) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(empty ? theme.muted.opacity(0.46) : theme.action)
            }
            .buttonStyle(.plain).disabled(empty).help("添加  ↩").accessibilityLabel("添加")
        }
        .padding(.leading, 16).padding(.trailing, 11)
        .frame(height: 50)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(entryFocused ? theme.accent.opacity(0.38) : theme.line))
        .padding(.horizontal, 19).padding(.vertical, 16)
    }

    private func addQuick() {
        do {
            var batch = try TodoImport.parse(quickTitle, day: board.day)
            if batch.count > 1 {
                try board.importBatch(quickTitle, day: board.day)
            } else {
                batch[0].state = .active
                guard board.save(batch[0], creating: true) else { return }
            }
            quickTitle = ""
            entryFocused = true
        } catch {
            board.notice = error.localizedDescription
        }
    }

    private func newSchedule() {
        let title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let event = Schedule.suggested(on: board.day)
        sheet = .edit(Todo(title: title, priority: .normal, state: .active, schedule: event), creating: true)
    }
}

extension Notification.Name {
    static let hidePlanner = Notification.Name("hidePlanner")
    static let focusPlanner = Notification.Name("focusPlanner")
}
