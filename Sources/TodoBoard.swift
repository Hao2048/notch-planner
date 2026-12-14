import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class TodoBoard: ObservableObject {
    @Published private(set) var todos: [Todo] = []
    @Published var section: TodoState = .active
    @Published var notice: String?
    @Published var day = Calendar.current.startOfDay(for: Date())
    @Published private(set) var deleted: Todo?
    private var deletedIndex = 0
    private var lastToday = Calendar.current.startOfDay(for: Date())
    @Published var hotkeyAvailable = true

    private let storage = TodoStorage()
    private let notifications = ReminderScheduler()
    private var timer: Timer?
    private var loaded = false

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func count(_ state: TodoState) -> Int {
        todos.filter { $0.state == state }.count
    }

    private func ordered(_ items: [Todo]) -> [Todo] {
        items.sorted { a, b in
            if let first = a.schedule, let second = b.schedule {
                return first.start < second.start
            }
            if (a.schedule == nil) != (b.schedule == nil) { return a.schedule != nil }
            return a.priority.rawValue < b.priority.rawValue
        }
    }

    var events: [Todo] {
        ordered(todos.filter { $0.state == .active && $0.schedule?.covers(day) == true })
    }

    var tasks: [Todo] {
        ordered(todos.filter { $0.state == .active && $0.schedule == nil })
    }

    func conflicts(_ schedule: Schedule, excluding id: UUID, includeDrafts: Bool) -> [Todo] {
        todos.filter {
            $0.id != id && ($0.state == .active || (includeDrafts && $0.state == .draft))
                && $0.schedule?.overlaps(schedule) == true
        }
    }

    var visibleTodos: [Todo] {
        let items = todos.filter { $0.state == section }
        return section == .done ? Array(items.reversed()) : ordered(items)
    }

    func refresh() {
        do {
            let today = Calendar.current.startOfDay(for: Date())
            if lastToday != today {
                if day == lastToday { day = today }
                lastToday = today
            }
            let updated = try storage.read()
            if updated != todos || !loaded {
                let existing = Set(todos.map(\.id))
                let isNewDraft = updated.contains { item in
                    item.state == .draft && !existing.contains(item.id)
                }
                todos = updated
                loaded = true
                if isNewDraft { section = .draft }
                reconcileReminders()
            }
        } catch {
            let message = "读取待办失败。\(error.localizedDescription)"
            if notice != message { notice = message }
        }
    }

    func save(_ todo: Todo, creating: Bool) -> Bool {
        let saved = change { items in
            if creating {
                items.append(todo)
            } else if let index = items.firstIndex(where: { $0.id == todo.id }) {
                let state = items[index].state
                items[index] = todo
                items[index].state = state
            }
        }
        if saved && todo.state == .active {
            section = .active
            if let event = todo.schedule { show(event.start) }
        }
        return saved
    }

    func show(_ date: Date) {
        day = Calendar.current.startOfDay(for: date)
    }

    @discardableResult
    func importBatch(_ text: String, day: Date = Date()) throws -> Int {
        let batch = try TodoImport.parse(text, day: day)
        todos = try storage.change { $0.append(contentsOf: batch) }
        section = .draft
        notice = nil
        return batch.count
    }

    func approveDrafts(_ ids: Set<UUID>) {
        let firstEvent = visibleTodos.first { ids.contains($0.id) && $0.schedule != nil }?.schedule
        if change({ items in
            for index in items.indices where ids.contains(items[index].id) && items[index].state == .draft {
                items[index].state = .active
            }
        }) {
            if let firstEvent { show(firstEvent.start) }
            section = todos.contains { $0.state == .draft } ? .draft : .active
        }
    }

    func toggle(_ id: UUID) {
        change { items in
            guard let index = items.firstIndex(where: { $0.id == id }), items[index].state != .draft else { return }
            items[index].state = items[index].state == .active ? .done : .active
        }
    }

    func updatePriority(_ priority: Priority, for id: UUID) {
        change { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].priority = priority
        }
    }

    func delete(_ id: UUID) {
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
        let removed = todos[index]
        if change({ $0.removeAll { $0.id == id } }) {
            deletedIndex = index
            deleted = removed
        }
    }

    func undoDelete() {
        guard let item = deleted else { return }
        if change({ items in
            if !items.contains(where: { $0.id == item.id }) {
                items.insert(item, at: min(deletedIndex, items.count))
            }
        }) {
            deleted = nil
            section = item.state
            if let event = item.schedule { show(event.start) }
        }
    }

    func dismissUndo() { deleted = nil }

    @discardableResult
    private func change(_ update: (inout [Todo]) -> Void) -> Bool {
        do {
            todos = try storage.change(update)
            notice = nil
            reconcileReminders()
            return true
        } catch {
            notice = "无法保存更改。\(error.localizedDescription)"
            return false
        }
    }

    private func reconcileReminders() {
        notifications.sync(todos.filter { $0.state == .active && $0.remindAt != nil }) { [weak self] message in
            self?.notice = message
        }
    }
}

@MainActor
private final class ReminderScheduler {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "todo."
    private var desired: [Todo] = []
    private var working = false

    func enable() async throws {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return
        case .notDetermined:
            if try await center.requestAuthorization(options: [.alert, .sound]) { return }
        default:
            break
        }
        throw TodoError.notificationsDisabled
    }

    func sync(_ todos: [Todo], report: @escaping (String) -> Void) {
        desired = todos
        guard !working else { return }
        working = true
        Task {
            var snapshot: [Todo]
            repeat {
                snapshot = desired
                await apply(snapshot, report: report)
            } while snapshot != desired
            working = false
        }
    }

    private func apply(_ todos: [Todo], report: (String) -> Void) async {
        let now = Date()
        let future = todos.compactMap { todo -> (Todo, Date)? in
            guard let date = todo.remindAt, date > now else { return nil }
            return (todo, date)
        }
        let pending = await center.pendingNotificationRequests()
        let ids = Set(future.map { prefix + $0.0.id.uuidString })
        center.removePendingNotificationRequests(withIdentifiers: pending.compactMap { request in
            request.identifier.hasPrefix(prefix) && !ids.contains(request.identifier) ? request.identifier : nil
        })
        guard !future.isEmpty else { return }
        do {
            try await enable()
            let pendingByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
            for (todo, date) in future {
                let id = prefix + todo.id.uuidString
                let time = date.timeIntervalSince1970
                let subtitle = todo.schedule.map { "日程  " + $0.timeRange } ?? "待办提醒"
                if let old = pendingByID[id]?.content,
                   old.title == todo.title, old.subtitle == subtitle, old.userInfo["time"] as? Double == time {
                    continue
                }
                let content = UNMutableNotificationContent()
                content.title = todo.title
                content.subtitle = subtitle
                content.sound = .default
                content.userInfo = ["time": time]
                let delay = max(1, date.timeIntervalSinceNow)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        } catch {
            report("提醒通知未安排。\(error.localizedDescription)")
        }
    }
}
