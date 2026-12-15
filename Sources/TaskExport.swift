import AppKit
import UniformTypeIdentifiers

enum TaskExport {
    static func csv(_ items: [Todo]) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func field(_ text: String) -> String {
            var value = text
            if let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first,
               "=+-@".contains(first) { value = "'" + value }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var rows = ["待办事项,优先级,状态,提醒时间,完成时间"]
        for item in items where item.schedule == nil {
            let completed = item.state == .done
            let stamp = completed ? item.completedAt.map(format.string(from:)) ?? "未记录" : ""
            let values = [item.title, item.priority.label, completed ? "已完成" : "未完成",
                          item.remindAt.map(format.string(from:)) ?? "", stamp]
            rows.append(values.map(field).joined(separator: ","))
        }
        return "\u{FEFF}" + rows.joined(separator: "\r\n") + "\r\n"
    }

    @MainActor static func save(_ board: TodoBoard) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "全部待办.csv"
        panel.title = "导出全部待办"
        panel.message = "包含未完成和已完成的待办，不含日程。"
        panel.prompt = "导出"
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try csv(board.todos).write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { board.notice = "导出失败。 " + error.localizedDescription }
    }
}
