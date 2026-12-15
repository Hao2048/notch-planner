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
    @Binding var unsaved: Bool
    let record: () -> Void
    let resize: (Int) -> Void
    @State private var completedOpen = false
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredID: UUID?
    @Environment(\.accessibilityShowButtonShapes) private var showAllControls
    @ObservedObject private var book = Notebook.shared
    @State private var exiting: Set<UUID> = []
    @State private var fading: Set<UUID> = []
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
        .onChange(of: preferredHeight, initial: true) { resize(preferredHeight) }
        .onChange(of: board.day) { completedOpen = false }
        .onChange(of: history.isEmpty) { if history.isEmpty { completedOpen = false } }
        .onReceive(NotificationCenter.default.publisher(for: .hidePlanner)) { _ in
            calendarOpen = false
            entryFocused = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPlanner)) { _ in
            if sheet == nil && (board.module == .tasks || board.module == .calendar) { entryFocused = true }
        }
    }

    private var planner: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    switch board.module {
                    case .audio:
                        heading("录音记录", count: 0)
                        icon("folder", "打开录音文件夹") {
                            do {
                                try FileManager.default.createDirectory(at: book.audio, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(book.audio)
                            } catch { book.error = error.localizedDescription }
                        }
                    case .notes:
                        heading("备忘录", count: book.files.count)
                    case .tasks:
                        heading(completedOpen ? "已完成" : "待办事项", count: items.count)
                        if !history.isEmpty { historyButton }
                        Button { TaskExport.save(board) } label: {
                            Label("导出", systemImage: "square.and.arrow.up")
                                .font(.system(size: 12, weight: .medium)).frame(height: 26)
                        }.buttonStyle(.plain).foregroundStyle(theme.accent)
                            .help("将全部待办导出为 CSV")
                    case .calendar:
                        dateTitle
                        if !history.isEmpty { historyButton }
                        if !Calendar.current.isDateInToday(board.day) {
                            Button("今天") { board.show(Date()) }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(theme.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    Spacer(minLength: 4)
                    toolbar
                }
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 12)
                if !board.hotkeyAvailable {
                    Text("快捷键已被占用，请点击灵动岛展开。")
                        .font(.caption).foregroundStyle(theme.muted).padding(.bottom, 8)
                }
                if board.module == .calendar { weekPicker }
            }
            .background(theme.header)
            theme.line.frame(height: 0.5).padding(.horizontal, 24)
            switch board.module {
            case .notes:
                NotebookView(book: book, unsaved: $unsaved)
            case .audio:
                clipList.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { entryFocused = false; book.reload() }
                Button(action: record) {
                    Label(book.recorder == nil ? "开始录音" : "停止并保存", systemImage: book.recorder == nil ? "record.circle" : "stop.circle.fill")
                        .font(.headline).foregroundStyle(.red).padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.red.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).disabled(book.requesting).padding(.vertical, 16)
            case .calendar, .tasks:
                content.id(board.module)
            }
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
            if !completedOpen && (board.module == .tasks || board.module == .calendar) { quickEntry }
        }
        .onChange(of: board.module) { completedOpen = false; calendarOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: .previewSelection)) { _ in completedOpen = false }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.surface.ignoresSafeArea())
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
    }

    @ViewBuilder private var clipList: some View {
        if book.clips.isEmpty {
            ContentUnavailableView("暂无录音", systemImage: "waveform",
                                   description: Text("录音结束后会自动保存在这里"))
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(book.clips, id: \.self) { url in
                        ClipRow(url: url, book: book)
                        Divider().padding(.leading, 44)
                    }
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(PlannerModule.allCases, id: \.self) { section in
                let selected = section == board.module
                Button { board.module = section } label: {
                    Text(section.rawValue).lineLimit(1)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.ink : theme.muted)
                    .padding(.horizontal, 9)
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
        .disabled(unsaved)
        .padding(3)
        .background(theme.ink.opacity(0.055), in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: board.module)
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

    private var history: [Todo] {
        board.todos.reversed().filter {
            $0.state == .done && !exiting.contains($0.id) &&
                (board.module == .calendar ? $0.schedule?.covers(board.day) == true : $0.schedule == nil)
        }
    }

    private var items: [Todo] {
        if completedOpen { return history }
        return board.module == .calendar ? board.events(including: exiting) : board.tasks(including: exiting)
    }

    private var preferredHeight: Int {
        if sheet != nil { return 550 }
        let extra = (board.notice != nil || board.deleted != nil ? 46 : 0) + (book.error.isEmpty ? 0 : 50)
        let height: Int
        switch board.module {
        case .notes: height = 256
        case .audio: height = 148 + max(148, book.clips.count * 62)
        case .calendar, .tasks:
            let calendar = board.module == .calendar
            let rows = items.reduce(0) { $0 + (calendar ? 64 : completedOpen || $1.remindAt != nil ? 60 : 44) }
            let header = calendar ? 128 : 56
            height = header + (completedOpen ? 0 : 82) + 24 + max(calendar ? 100 : 88, rows)
        }
        return min(400, height) + extra
    }

    private var historyButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { completedOpen.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: completedOpen ? "chevron.left" : "checkmark.circle")
                Text(completedOpen ? "返回" : "已完成 \(history.count)")
            }
            .font(.system(size: 12, weight: .medium)).lineLimit(1)
            .foregroundStyle(completedOpen ? theme.accent : theme.muted)
            .padding(.horizontal, 9).frame(height: 26)
            .background(theme.ink.opacity(0.065), in: Capsule())
        }.buttonStyle(.plain)
    }

    private var content: some View {
        let calendar = board.module == .calendar
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: calendar ? "calendar" : "checkmark.circle")
                            .foregroundStyle(calendar ? theme.calendar : theme.reminders)
                        Text(calendar ? "当天暂无日程" : "暂无待办").foregroundStyle(theme.muted)
                        if calendar {
                            Button("新建日程") { newSchedule() }.buttonStyle(.plain).foregroundStyle(theme.accent)
                        }
                    }.frame(maxWidth: .infinity, minHeight: calendar ? 100 : 88)
                }
                ForEach(items) { item in row(item) }
            }.padding(.horizontal, 26).padding(.vertical, 12)
        }.id(calendar ? board.day : Date.distantPast).id(completedOpen)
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
            if overnight {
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

    private func toggleCompletion(_ item: Todo) {
        guard item.state == .active, !reduceMotion else {
            board.toggle(item.id)
            return
        }
        guard !exiting.contains(item.id) else { return }
        // Commit immediately. Keep only the row visible for the checkmark and exit.
        withAnimation(.easeOut(duration: 0.13)) {
            _ = exiting.insert(item.id)
            board.toggle(item.id)
        }
        guard board.todos.contains(where: { $0.id == item.id && $0.state == .done }) else {
            exiting.remove(item.id)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.easeIn(duration: 0.17)) { _ = fading.insert(item.id) }
            try? await Task.sleep(for: .milliseconds(170))
            withAnimation(.smooth(duration: 0.2)) { _ = exiting.remove(item.id) }
            try? await Task.sleep(for: .milliseconds(220))
            fading.remove(item.id)
        }
    }

    private func row(_ item: Todo) -> some View {
        let event = item.schedule
        let completed = item.state == .done
        let leaving = exiting.contains(item.id)
        let hovered = hoveredID == item.id
        return HStack(spacing: 10) {
            Group {
                Button { toggleCompletion(item) } label: {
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
                        if completed && !leaving {
                            Group {
                                if let stamp = item.completedAt {
                                    Text("完成于 ") + Text(stamp, format: .dateTime.year().month().day().hour().minute().second())
                                } else { Text("完成时间未记录") }
                            }.font(.caption).foregroundStyle(theme.muted)
                        }
                        if let event, !completed || leaving { eventInfo(event, item: item) }
                        if let reminder = item.remindAt, !completed || leaving {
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
            if event == nil && (!completed || leaving) {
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
                .opacity(hovered || showAllControls ? 1 : 0)
                .allowsHitTesting(hovered || showAllControls)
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
        .disabled(leaving)
        .opacity(leaving && fading.contains(item.id) ? 0 : 1)
        .offset(x: leaving && fading.contains(item.id) ? 12 : 0)
        .transition(.opacity)
    }

    @ViewBuilder
    private func eventInfo(_ event: Schedule, item: Todo) -> some View {
        if let clash = board.conflicts(event, excluding: item.id).first {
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
            Button {
                if board.module == .calendar { newSchedule() }
                else { sheet = .edit(Todo(title: quickTitle, priority: .normal, state: .active), creating: true) }
            } label: {
                Image(systemName: board.module == .calendar ? "calendar.badge.plus" : "plus.circle").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.calendar).frame(width: 23, height: 33)
            }.buttonStyle(.plain).keyboardShortcut("n").help("新建  ⌘N").accessibilityLabel("新建" + board.module.rawValue)
            TextField("", text: $quickTitle, prompt: Text(board.module == .calendar ? "输入「14:00-15:00 周会」" : "添加待办…").foregroundColor(theme.muted))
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
