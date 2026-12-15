import SwiftUI

struct BatchSheet: View {
    @ObservedObject var board: TodoBoard
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var appearance
    @State private var content = ""
    @State private var error: String?
    @State private var copied = false
    @FocusState private var editorFocused: Bool

    var body: some View {
        let theme = PanelTheme(dark: appearance == .dark)
        VStack(alignment: .leading, spacing: 12) {
            Text("批量导入").font(.system(size: 19, weight: .semibold))
            Text("每行一项，例如「明天 14:00-15:00 产品评审」或「[高] 准备材料」。只写时段会排在\(board.day.shortDay)。也支持 JSON。")
                .font(.system(size: 12))
                .foregroundStyle(theme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $content)
                .font(.system(size: 13))
                .focused($editorFocused)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(theme.row, in: RoundedRectangle(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(editorFocused ? theme.accent.opacity(0.45) : theme.line) }
                .frame(minHeight: 170)
                .accessibilityLabel("批量待办与日程")
                .onChange(of: content) { error = nil }
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Button(copied ? "已复制 AI 写入指令" : "复制 AI 写入指令") {
                    let helper = Bundle.main.url(forResource: "写入待办", withExtension: nil)
                        ?? Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("写入待办")
                    let script = helper.path
                    let quoted = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
                    let prompt = """
                    请把我指定的事项整理成 JSON 数组，每条包含 title 和 priority。priority 使用 high、normal 或 low，任务标题具体可执行。有明确起止时间的日程要同时加 startAt 和 endAt。只有我明确给出提醒时间时才加 remindAt，使用带时区的 ISO 8601 时间。通过终端的标准输入一次交给下列程序，导入后直接加入日程和待办。

                    \(quoted) - <<'JSON'
                    [{"title":"整理会议纪要","priority":"high"}]
                    JSON
                    """
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt, forType: .string)
                    copied = true
                }
                .buttonStyle(.plain).foregroundStyle(theme.accent)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(PanelButton()).keyboardShortcut(.cancelAction)
                Button("确认导入") {
                    do {
                        try board.importBatch(content, day: board.day)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .buttonStyle(PanelButton(primary: true))
                .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(theme.surface.ignoresSafeArea())
        .foregroundStyle(theme.ink)
        .tint(theme.accent)
        .task {
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            editorFocused = true
        }
    }
}
