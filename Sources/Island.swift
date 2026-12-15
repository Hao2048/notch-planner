import AppKit
import SwiftUI

enum IslandTool { case recording, memo }

enum IslandMode: Hashable {
    case compact, meetings, tasks, open, live, memo
}

struct IslandLayout: Equatable {
    let centerX: CGFloat
    let top: CGFloat
    let cutout: CGFloat
    let barHeight: CGFloat
    let bodyHeight: CGFloat

    init(screen: NSScreen) {
        let frame = screen.frame
        let inset = screen.safeAreaInsets.top
        let left = screen.auxiliaryTopLeftArea?.maxX ?? frame.midX - 100
        let right = screen.auxiliaryTopRightArea?.minX ?? frame.midX + 100
        centerX = frame.midX.rounded()
        cutout = inset > 0 ? ceil(max(centerX - left, right - centerX) + 3) * 2 : 0
        top = inset > 0 ? frame.maxY : min(frame.maxY - 26, screen.visibleFrame.maxY) - 5
        barHeight = max(34, inset + 4)
        bodyHeight = min(550, max(460, top - screen.visibleFrame.minY - barHeight - 12))
    }

    let toolsHeight: CGFloat = 58
    var headerWidth: CGFloat { cutout + 230 }

    func size(_ mode: IslandMode, rows: Int = 0) -> CGSize {
        switch mode {
        case .compact: return CGSize(width: max(402, headerWidth), height: barHeight + toolsHeight)
        case .meetings, .tasks:
            return CGSize(width: max(402, cutout + 230), height: barHeight + toolsHeight + 115 + CGFloat(max(0, min(3, rows) - 1)) * 32)
        case .live: return CGSize(width: headerWidth, height: barHeight)
        case .memo: return CGSize(width: 558, height: barHeight + 256)
        case .open: return CGSize(width: 558, height: barHeight + min(bodyHeight, rows > 0 ? CGFloat(rows) : 324))
        }
    }

    func frame(_ mode: IslandMode, rows: Int = 0) -> NSRect {
        let size = size(mode, rows: rows)
        return NSRect(x: centerX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }
}

extension IslandLayout {
    var trigger: NSRect {
        // Include the last screen pixel and a narrow strip just under the camera.
        NSRect(x: centerX - headerWidth / 2, y: top - barHeight, width: headerWidth, height: barHeight)
    }

    func previewMode(at point: NSPoint, current: IslandMode) -> IslandMode {
        let dx = point.x - centerX
        // Allow a diagonal move from the camera into either list between samples.
        // Once a list is open, reading below the header must not switch sides.
        let allowance: CGFloat = current == .compact ? 12 : 5
        if point.y < top - barHeight - allowance { return current }
        let middle = max(21, cutout / 2)
        if dx < -middle { return .meetings }
        if dx > middle { return .tasks }
        return current
    }
}

// The island hugs the top edge with two small inward curves around the camera.
struct IslandShape: Shape {
    let attached: Bool

    func path(in rect: CGRect) -> Path {
        if !attached {
            return RoundedRectangle(cornerRadius: min(29, rect.height / 2), style: .continuous).path(in: rect)
        }
        let x = rect.width, y = rect.height
        let lip: CGFloat = 7
        let radius = min(31, 10 + y * 0.12)
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: x, y: 0))
        path.addQuadCurve(to: CGPoint(x: x - lip, y: lip), control: CGPoint(x: x - lip, y: 0))
        path.addLine(to: CGPoint(x: x - lip, y: y - radius))
        path.addCurve(to: CGPoint(x: x - lip - radius, y: y),
                      control1: CGPoint(x: x - lip, y: y - radius * 0.36),
                      control2: CGPoint(x: x - lip - radius * 0.36, y: y))
        path.addLine(to: CGPoint(x: lip + radius, y: y))
        path.addCurve(to: CGPoint(x: lip, y: y - radius),
                      control1: CGPoint(x: lip + radius * 0.36, y: y),
                      control2: CGPoint(x: lip, y: y - radius * 0.36))
        path.addLine(to: CGPoint(x: lip, y: lip))
        path.addQuadCurve(to: .zero, control: CGPoint(x: lip, y: 0))
        return path
    }
}

struct IslandSummary {
    let meetings: [Todo]
    let tasks: [Todo]
    let next: Schedule?
    let now: Date

    init(items: [Todo], now: Date) {
        self.now = now
        let active = items.filter { $0.state == .active }
        tasks = active.filter { $0.schedule == nil }.sorted { $0.priority.rawValue < $1.priority.rawValue }
        meetings = active.filter { ($0.schedule?.end ?? .distantPast) > now }
            .sorted { ($0.schedule?.start ?? .distantFuture) < ($1.schedule?.start ?? .distantFuture) }
        next = meetings.lazy.compactMap(\.schedule).first { $0.start >= now }
    }

    var stamp: String {
        next?.start.clockTime ?? (meetings.isEmpty ? "无会议" : "进行中")
    }

    func day(_ date: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return "今天" }
        if Calendar.current.isDate(date, inSameDayAs: now.addingDays(1)) { return "明天" }
        let c = Calendar.current
        return "\(c.component(.month, from: date))/\(c.component(.day, from: date))"
    }

    // A shared viewport prevents the cursor falling off a shorter second page.
    var previewRows: Int { min(3, max(meetings.count, tasks.count)) }
}

@MainActor
final class IslandState: ObservableObject {
    @Published var mode: IslandMode = .compact
    @Published var layout: IslandLayout
    @Published var summary: IslandSummary
    var editorHeight = 324 {
        didSet { if editorHeight != oldValue { resizeEditor() } }
    }
    var resizeEditor: () -> Void = {}
    var editorFrame: NSRect { layout.frame(.open, rows: editorHeight) }
    var openTool: (IslandTool) -> Void = { _ in }
    var toggle: () -> Void = {}

    init(layout: IslandLayout, items: [Todo]) {
        self.layout = layout
        summary = IslandSummary(items: items, now: Date())
    }

    var frame: NSRect { layout.frame(mode, rows: summary.previewRows) }
}

extension Notification.Name {
    static let quickMemo = Notification.Name("quickMemo")
    static let previewSelection = Notification.Name("previewSelection")
}

// Keep the form alive in its own window so hiding it never discards a partial edit.
struct IslandEditor: View {
    @ObservedObject var island: IslandState
    @ObservedObject var board: TodoBoard
    @ObservedObject private var book = Notebook.shared
    @State private var unsaved = false
    @State private var input = ""
    @State private var sheet: PanelSheet?

    @ViewBuilder private var moduleStatus: some View {
        switch board.module {
        case .calendar:
            let events = board.todos.filter { $0.schedule?.covers(board.day) == true }
            let pending = events.filter { $0.state == .active }.count
            Label(events.isEmpty ? "暂无日程" : pending == 0 ? "日程已完成" : "剩余日程 \(pending)/\(events.count)",
                  systemImage: "calendar").foregroundStyle(.orange)
        case .tasks:
            let tasks = board.todos.filter { $0.schedule == nil }
            let done = tasks.filter { $0.state == .done }.count
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(1, tasks.count)))
                        .stroke(.mint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }.frame(width: 13, height: 13)
                Text(tasks.isEmpty ? "暂无待办" : "完成 \(done)/\(tasks.count)")
            }.help("全部待办完成进度")
        case .notes:
            Label(unsaved ? "未保存" : book.noteStatus, systemImage: unsaved ? "exclamationmark.circle" : "note.text")
                .foregroundStyle(.yellow)
        case .audio:
            Label(book.requesting ? "授权中" : "录音 \(book.clips.count) 条", systemImage: "waveform")
                .foregroundStyle(.red)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    Button("批量导入") { sheet = .batch }
                        .keyboardShortcut("i").disabled(sheet != nil || unsaved)
                    Text("展开或收起  ⌃⇧空格")
                    Divider()
                    Button("退出待办提醒") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("更多选项")
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    let info = IslandSummary(items: board.todos, now: tick.date)
                    HStack(spacing: 5) {
                        Image(systemName: info.next == nil ? "clock" : "calendar").foregroundStyle(.orange)
                        if let next = info.next {
                            Text(info.day(next.start) + " " + next.start.clockTime)
                        } else if !info.meetings.isEmpty { Text("日程进行中") }
                        else { Text(tick.date, format: .dateTime.hour().minute()) }
                    }.monospacedDigit().lineLimit(1).help("下一场日程或当前时间")
                }
                Spacer(minLength: island.layout.cutout)
                if book.recorder != nil { RecordControl(book: book) }
                else { moduleStatus.lineLimit(1).monospacedDigit() }
                Button(action: island.toggle) {
                    Image(systemName: "chevron.up").frame(width: 24, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("收起灵动岛  Esc")
            }
            .foregroundStyle(.white.opacity(0.75))
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 24)
            .frame(height: island.layout.barHeight)
            if !book.error.isEmpty {
                HStack {
                    Text(book.error).foregroundStyle(.orange)
                    Button("关闭") { book.error = "" }
                }.font(.caption).padding(8)
            }
            TodoPanelView(board: board, quickTitle: $input, sheet: $sheet, unsaved: $unsaved,
                          record: { island.openTool(.recording) }, resize: { island.editorHeight = $0 })
        }
        .onReceive(NotificationCenter.default.publisher(for: .previewSelection)) { event in
            guard sheet == nil, !unsaved else { return }
            if event.object as? IslandTool == .memo { board.module = .notes }
            else if let mode = event.object as? IslandMode {
                if mode == .tasks { board.module = .tasks }
                else if mode == .meetings {
                    board.module = .calendar
                    if let event = island.summary.meetings.first?.schedule { board.show(max(Date(), event.start)) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickMemo)) { _ in
            guard sheet == nil, !unsaved else { NSSound.beep(); return }
            book.lastNote = nil
            board.module = .notes
        }
        .padding(.horizontal, 7)
        .background(IslandSurface(tint: .white, strength: 0.038))
        .islandOutline(attached: island.layout.cutout > 0)
        .preferredColorScheme(.dark)
    }
}

private struct IslandSurface: View {
    let tint: Color
    let strength: Double
    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(white: 0.055), Color(white: 0.085)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(strength), .clear], center: .bottomLeading,
                           startRadius: 0, endRadius: 310)
        }
    }
}

private extension View {
    func islandOutline(attached: Bool) -> some View {
        let shape = IslandShape(attached: attached)
        return overlay(shape.stroke(LinearGradient(colors: [.clear, .white.opacity(0.16)],
                                                    startPoint: .top, endPoint: .bottom), lineWidth: 1.4))
            .clipShape(shape)
    }
}

struct IslandPreview: View {
    @ObservedObject var island: IslandState
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private let theme = PanelTheme(dark: true)

    var body: some View {
        let data = island.summary
        let detailed = island.mode != .compact
        let calendar = island.mode == .meetings
        let size = island.frame.size
        return VStack(spacing: 0) {
            if island.mode == .live {
                LiveBadge(island: island)
            } else {
                Button(action: island.toggle) {
                    summary(data)
                        .frame(width: island.layout.headerWidth, height: island.layout.barHeight)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(data.stamp)，\(data.tasks.count) 项待办，点击展开")
                HStack(spacing: 10) {
                    IslandShortcut(tool: .recording, island: island)
                    IslandShortcut(tool: .memo, island: island)
                }
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .frame(height: island.layout.toolsHeight)
                if detailed {
                    Button(action: island.toggle) {
                        pages(data, calendar: calendar, size: size)
                            .contentShape(Rectangle())
                    }
                    .transition(.identity)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.black)
        .islandOutline(attached: island.layout.cutout > 0)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    // Keep both panes mounted. A single animatable offset can reverse mid-gesture
    // without inserting a third view or briefly superimposing two text labels.
    private func pages(_ data: IslandSummary, calendar: Bool, size: CGSize) -> some View {
        let width = size.width
        let height = size.height - island.layout.barHeight - island.layout.toolsHeight
        return HStack(spacing: 0) {
            page(data, calendar: true).frame(width: width, height: height)
            page(data, calendar: false).frame(width: width, height: height)
        }
        .fixedSize(horizontal: true, vertical: false)
        .offset(x: calendar ? 0 : -width)
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
        .background(IslandSurface(tint: calendar ? theme.calendar : theme.reminders, strength: 0.085))
        .animation(reducedMotion ? nil : .smooth(duration: 0.205), value: calendar)
    }

    private func summary(_ data: IslandSummary) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "calendar").foregroundStyle(theme.calendar)
                VStack(spacing: 0) {
                    if let next = data.next, data.day(next.start) != "今天" {
                        Text(data.day(next.start)).font(.system(size: 10, weight: .medium))
                    }
                    Text(data.stamp).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Wing(active: island.mode == .meetings, tint: theme.calendar))
            Color.clear.frame(width: island.layout.cutout)
            HStack(spacing: 6) {
                Image(systemName: "checklist").foregroundStyle(theme.reminders)
                Text("待办 \(data.tasks.count)").monospacedDigit()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Wing(active: island.mode == .tasks, tint: theme.reminders))
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
    }

    private struct Wing: ViewModifier {
        let active: Bool
        let tint: Color
        @Environment(\.accessibilityReduceMotion) private var reduce
        func body(content: Content) -> some View {
            content
                .foregroundStyle(active ? tint : .white)
                .overlay(alignment: .bottom) {
                    Capsule().fill(tint).frame(width: active ? 30 : 5, height: 2)
                        .opacity(active ? 1 : 0)
                        .animation(reduce ? nil : .easeInOut(duration: 0.15), value: active)
                }
        }
    }

    private func page(_ data: IslandSummary, calendar: Bool) -> some View {
        let items = calendar ? data.meetings : data.tasks
        let color = calendar ? theme.calendar : theme.reminders
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(calendar ? "会议" : "待办").font(.system(size: 14, weight: .semibold))
                Text(calendar ? "\(items.count) 场" : "\(items.count) 项")
                    .foregroundStyle(color).font(.system(size: 13, weight: .medium))
                Spacer()
                Text(items.count > 3 ? "另有 \(items.count - 3) \(calendar ? "场" : "项")" : "展开")
                    .font(.system(size: 12))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(theme.muted)
            .frame(height: 36)
            HStack(spacing: 13) {
                PlannerGlyph(date: calendar ? (items.first?.schedule?.start ?? data.now) : nil)
                VStack(alignment: .leading, spacing: 4) {
                    Text(items.first?.title ?? (calendar ? "暂无会议" : "待办已清空"))
                        .font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if let first = items.first {
                        if let time = first.schedule {
                            Text((time.start <= data.now ? "进行中" : data.day(time.start)) + "  " + time.timeRange)
                                .monospacedDigit().foregroundStyle(theme.muted)
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: "flag.fill").font(.caption).foregroundStyle(theme.priority(first.priority))
                                Text(first.priority.label + "优先级")
                                if let date = first.remindAt {
                                    Text("·  " + data.day(date) + " " + date.clockTime + " 提醒")
                                }
                            }.foregroundStyle(theme.muted)
                        }
                    } else {
                        Text(calendar ? "点击展开，安排下一场会议" : "点击展开，记下新的待办").foregroundStyle(theme.muted)
                    }
                }
                .font(.system(size: 13)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: items.count > 1 ? 65 : nil)
            .frame(maxHeight: items.count > 1 ? nil : .infinity)
            ForEach(items.dropFirst().prefix(2)) { item in
                HStack(spacing: 10) {
                    if let time = item.schedule {
                        Text(data.day(time.start) + "  " + time.start.clockTime)
                            .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(theme.muted)
                            .frame(minWidth: 80, alignment: .leading)
                    } else {
                        Image(systemName: "flag.fill").font(.caption).foregroundStyle(theme.priority(item.priority))
                        Text(item.priority.label).foregroundStyle(theme.muted).font(.caption)
                    }
                    Text(item.title).font(.system(size: 13)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .top) { theme.line.frame(height: 0.5) }
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 14)
        .multilineTextAlignment(.leading)
    }
}

private struct IslandShortcut: View {
    let tool: IslandTool
    let island: IslandState
    @ObservedObject private var book = Notebook.shared
    @State private var hovered = false

    var body: some View {
        let audio = tool == .recording
        let tint: Color = audio ? .pink : .yellow
        return Button { island.openTool(tool) } label: {
            HStack(spacing: 8) {
                Image(systemName: audio ? "waveform" : "square.and.pencil")
                    .foregroundStyle(tint)
                Text(audio ? (book.recorder == nil ? "录音" : "录音中") : "备忘录")
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14).frame(height: 36)
            .background(tint.opacity(hovered ? 0.26 : 0.12), in: Capsule())
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

private struct LiveBadge: View {
    let island: IslandState
    @ObservedObject private var book = Notebook.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        Button { island.openTool(.recording) } label: {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: !reduce)
                    Text(book.requesting ? "授权中" : "录音中")
                }.frame(maxWidth: .infinity)
                Color.clear.frame(width: island.layout.cutout)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let t = Int(book.recorder?.currentTime ?? 0)
                    HStack(spacing: 6) {
                        Text(String(format: "%02d:%02d", t / 60, t % 60)).monospacedDigit()
                        Image(systemName: "stop.circle.fill").font(.system(size: 16))
                    }
                }.frame(maxWidth: .infinity)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.red).frame(maxHeight: .infinity).contentShape(Rectangle())
        }.disabled(book.requesting).help("点击停止并保存录音").accessibilityLabel("停止并保存录音")
    }
}
