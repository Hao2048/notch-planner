import Darwin
import Foundation

enum Priority: Int, Codable, CaseIterable, Identifiable {
    case high, normal, low

    var id: Self { self }

    var label: String {
        switch self {
        case .high: return "高"
        case .normal: return "中"
        case .low: return "低"
        }
    }

    static func parse(_ value: String) -> Self? {
        switch value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "高", "high", "p1": return .high
        case "中", "normal", "medium", "p2": return .normal
        case "低", "low", "p3": return .low
        default: return nil
        }
    }
}

enum TodoState: String, Codable {
    case active, done

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        // Older imports used "draft" for items awaiting approval.
        if value == "draft" { self = .active }
        else if let state = Self(rawValue: value) { self = state }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知事项状态") }
    }
}

struct Todo: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var priority: Priority
    var state: TodoState
    var remindAt: Date?
    var schedule: Schedule?
    var completedAt: Date?
}

enum TodoError: LocalizedError {
    case invalidUTF8
    case emptyBatch
    case malformedJSON
    case invalidItem(Int, String)
    case inaccessibleStorage(Int32)
    case reminderInPast
    case notificationsDisabled

    var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return "请使用 UTF-8 文本或 JSON。"
        case .emptyBatch:
            return "这批内容没有可导入的待办。"
        case .malformedJSON:
            return "JSON 格式有误。请输入由待办对象组成的数组。"
        case let .invalidItem(number, message):
            return "第 \(number) 项\(message)"
        case let .inaccessibleStorage(code):
            return "无法访问本地待办数据（\(String(cString: strerror(code)))）。"
        case .reminderInPast:
            return "请把提醒时间设在将来。"
        case .notificationsDisabled:
            return "请在「系统设置 → 通知」中允许待办提醒发送通知。"
        }
    }
}

struct TodoStorage {
    let directory: URL

    init() {
        if let path = ProcessInfo.processInfo.environment["TODO_REMINDER_HOME"], !path.isEmpty {
            directory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            #if DMG_BUILD
            directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("NotchPlanner", isDirectory: true)
            #else
            directory = Bundle.main.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent("数据", isDirectory: true)
            #endif
        }
    }

    func read() throws -> [Todo] {
        try withLock(LOCK_SH) { try readUnlocked() }
    }

    @discardableResult
    func change(_ apply: (inout [Todo]) -> Void) throws -> [Todo] {
        try withLock(LOCK_EX) {
            var todos = try readUnlocked()
            let original = todos
            apply(&todos)
            if todos != original {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(todos).write(to: file, options: .atomic)
            }
            return todos
        }
    }

    private var file: URL {
        directory.appendingPathComponent("待办.json")
    }

    private func readUnlocked() throws -> [Todo] {
        do {
            return try JSONDecoder().decode([Todo].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private func withLock<T>(_ operation: Int32, _ action: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lock = open(directory.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw TodoError.inaccessibleStorage(errno) }
        defer { close(lock) }
        while flock(lock, operation) != 0 {
            guard errno == EINTR else { throw TodoError.inaccessibleStorage(errno) }
        }
        return try action()
    }
}

enum TodoImport {
    private struct Entry: Decodable {
        var title: String
        var priority: String?
        var remindAt: String?
        var startAt: String?
        var endAt: String?
    }

    static func parse(_ data: Data) throws -> [Todo] {
        guard let text = String(data: data, encoding: .utf8) else { throw TodoError.invalidUTF8 }
        return try parse(text)
    }

    static func parse(_ text: String, day: Date = Date()) throws -> [Todo] {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if input.hasPrefix("```"), input.hasSuffix("```"),
           let endOfOpeningFence = input.firstIndex(where: \.isNewline) {
            input = String(input[input.index(after: endOfOpeningFence)...].dropLast(3))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let looksLikeJSON = input.hasPrefix("{")
            || input.range(of: #"^\[\s*(?:\{|\]|")"#, options: .regularExpression) != nil
        let todos = looksLikeJSON
            ? try parseJSON(input)
            : try parseLines(input, day: day)
        guard !todos.isEmpty else { throw TodoError.emptyBatch }
        return todos
    }

    private static func parseJSON(_ input: String) throws -> [Todo] {
        let entries: [Entry]
        do {
            entries = try JSONDecoder().decode([Entry].self, from: Data(input.utf8))
        } catch let DecodingError.typeMismatch(_, context) {
            if let index = context.codingPath.first?.intValue {
                throw TodoError.invalidItem(index + 1, "字段类型有误。")
            }
            throw TodoError.malformedJSON
        } catch let DecodingError.keyNotFound(_, context) {
            if let index = context.codingPath.first?.intValue {
                throw TodoError.invalidItem(index + 1, "缺少 title。")
            }
            throw TodoError.malformedJSON
        } catch {
            throw TodoError.malformedJSON
        }
        return try entries.enumerated().map { index, entry in
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw TodoError.invalidItem(index + 1, "标题为空。") }
            let priority: Priority
            if let value = entry.priority {
                guard let parsed = Priority.parse(value) else {
                    throw TodoError.invalidItem(index + 1, "的优先级须为高、中或低。")
                }
                priority = parsed
            } else {
                priority = .normal
            }
            func timestamp(_ value: String) throws -> Date {
                if let date = try? Date(value, strategy: .iso8601) { return date }
                let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
                guard let date = try? Date(value, strategy: format) else {
                    throw TodoError.invalidItem(index + 1, "的日期时间须为带时区的 ISO 8601 格式。")
                }
                return date
            }
            var schedule: Schedule?
            if entry.startAt != nil || entry.endAt != nil {
                guard let start = entry.startAt, let end = entry.endAt else {
                    throw TodoError.invalidItem(index + 1, "需要同时填写 startAt 和 endAt。")
                }
                schedule = try Schedule(start: timestamp(start), end: timestamp(end), line: index + 1)
            }
            return try Todo(title: title, priority: priority, state: .active,
                            remindAt: entry.remindAt.map(timestamp), schedule: schedule)
        }
    }

    private static func parseLines(_ input: String, day: Date) throws -> [Todo] {
        try input.split(whereSeparator: \.isNewline).enumerated().compactMap { index, line in
            var title = line.trimmingCharacters(in: .whitespaces)
            guard !title.hasPrefix("#"), !["---", "***", "```"].contains(title) else { return nil }
            title = title.replacingOccurrences(of: #"^\s*(?:[-*+•]|\d+[.、)）])\s+"#, with: "", options: .regularExpression)
            guard !title.lowercased().hasPrefix("[x]") else { return nil }
            title = title.replacingOccurrences(of: #"^\[ \]\s*"#, with: "", options: .regularExpression)
            var priority = Priority.normal
            if let prefix = title.range(of: #"^(?:\[(高|中|低|p[123]|high|normal|medium|low)\]|【(高|中|低)】)\s*"#, options: [.regularExpression, .caseInsensitive]) {
                let token = title[prefix].trimmingCharacters(in: CharacterSet(charactersIn: "[]【】 \t"))
                priority = Priority.parse(token) ?? .normal
                title.removeSubrange(prefix)
            }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let schedule = try Schedule.extract(from: &title, day: day, line: index + 1)
            return Todo(title: title, priority: priority, state: .active, schedule: schedule)
        }
    }
}
