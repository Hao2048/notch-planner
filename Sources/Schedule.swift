import Foundation

struct Schedule: Codable, Equatable {
    let start: Date
    let end: Date

    init(start: Date, end: Date, line: Int = 1) throws {
        guard end > start else {
            throw TodoError.invalidItem(line, "结束时间须晚于开始时间。跨天请在日程编辑中指定日期。")
        }
        self.start = start
        self.end = end
    }

    func covers(_ day: Date) -> Bool {
        guard let interval = Calendar.current.dateInterval(of: .day, for: day) else { return false }
        return start < interval.end && end > interval.start
    }

    func overlaps(_ other: Schedule) -> Bool {
        start < other.end && other.start < end
    }

    var timeRange: String {
        let prefix = Calendar.current.isDate(start, inSameDayAs: end) ? "" : end.shortDay + " "
        return "\(start.clockTime) – \(prefix)\(end.clockTime)"
    }

    // A time range must contain a clock marker, so version numbers and ordinary dates stay intact.
    private static let timePattern = try! NSRegularExpression(pattern:
        #"(?<![0-9:：])(?:(今天|明天|后天|\d{4}-\d{1,2}-\d{1,2})\s*)?(上午|下午|晚上|中午|早上)?\s*(\d{1,2})\s*(?:[:：](\d{1,2})|点(?:(半|\d{1,2})分?)?)\s*(?:到|至|[-~～—–])\s*(上午|下午|晚上|中午|早上)?\s*(\d{1,2})\s*(?:[:：](\d{1,2})|点(?:(半|\d{1,2})分?)?)(?![0-9])"#)

    static func extract(from title: inout String, day: Date, line: Int) throws -> Schedule? {
        guard let match = timePattern.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range, in: title) else { return nil }
        let source = title
        func part(_ index: Int) -> String? {
            Range(match.range(at: index), in: source).map { String(source[$0]) }
        }
        let calendar = Calendar.current
        let date: Date
        let invalid = TodoError.invalidItem(line, "时间无效，请按 14:00–15:00 的格式输入。")
        switch part(1) {
        case "今天": date = Date()
        case "明天": date = calendar.date(byAdding: .day, value: 1, to: Date())!
        case "后天": date = calendar.date(byAdding: .day, value: 2, to: Date())!
        case let value?:
            let parts = value.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { throw invalid }
            let fields = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            guard fields.isValidDate(in: calendar), let result = calendar.date(from: fields) else { throw invalid }
            date = result
        case nil: date = day
        }
        func clock(hour index: Int, period: String?) throws -> Date {
            guard var hour = Int(part(index) ?? "") else { throw invalid }
            let minutes = part(index + 1) ?? part(index + 2) ?? "0"
            let minute = minutes == "半" ? 30 : Int(minutes) ?? -1
            if ["下午", "晚上"].contains(period), hour < 12 { hour += 12 }
            if period == "中午", (1...5).contains(hour) { hour += 12 }
            if ["上午", "早上"].contains(period), hour == 12 { hour = 0 }
            var fields = calendar.dateComponents([.year, .month, .day], from: date)
            fields.hour = hour
            fields.minute = minute
            guard fields.isValidDate(in: calendar), let result = calendar.date(from: fields) else { throw invalid }
            return result
        }
        let start = try clock(hour: 3, period: part(2))
        let end = try clock(hour: 7, period: part(6) ?? part(2))
        title.removeSubrange(range)
        title = title.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "，,：:")))
        guard !title.isEmpty else { throw TodoError.invalidItem(line, "需要填写日程名称。") }
        return try Schedule(start: start, end: end, line: line)
    }
}

extension Date {
    var clockTime: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: self)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    var shortDay: String {
        let calendar = Calendar.current
        return "\(calendar.component(.month, from: self))月\(calendar.component(.day, from: self))日"
    }

    func addingDays(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: self) ?? self
    }
}
