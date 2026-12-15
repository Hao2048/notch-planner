import SwiftUI
import AVFoundation

struct GlassAction: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 32, height: 32)
            .background(.white.opacity(configuration.isPressed ? 0.17 : 0.07), in: Circle())
            .scaleEffect(configuration.isPressed && !reduce ? 0.92 : 1)
            .animation(reduce ? nil : .smooth(duration: 0.16), value: configuration.isPressed)
    }
}

struct MemoRow: View {
    let url: URL
    let title: String?
    let current: String?
    let action: () -> Void
    @State private var preview = ""
    @State private var date = Date()
    @State private var hovered = false

    var body: some View {
        let parts = (current ?? preview).split(separator: "\n", maxSplits: 1)
        let active = current != nil
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title ?? String(parts.first ?? "空白备忘录")).font(.system(size: 14, weight: .semibold))
                HStack(spacing: 6) {
                    Text(date, format: .dateTime.month().day()).fixedSize()
                    if title != nil { Text(String(parts.first ?? "")) }
                    else if parts.count > 1 { Text(String(parts[1])) }
                }.font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? Color.yellow.opacity(0.16) : .white.opacity(hovered ? 0.07 : 0),
                            in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .task(id: active) {
                date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                if !active { preview = (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
            }
    }
}

private func elapsed(_ time: TimeInterval) -> String {
    let n = Int(time)
    return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
}

struct ClipRow: View {
    let url: URL
    @ObservedObject var book: Notebook
    @State private var duration = ""
    @State private var date = Date()
    var body: some View {
        HStack(spacing: 12) {
            Button {
                if !NSWorkspace.shared.open(url) { book.error = "无法打开录音文件" }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(date, format: .dateTime.month().day().hour().minute().second()).font(.headline)
                        Text(duration).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                Image(systemName: "folder")
            }.buttonStyle(GlassAction()).help("在访达中显示").accessibilityLabel("定位录音")
        }.padding(.vertical, 10)
        .task {
            date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            if let time = try? await AVURLAsset(url: url).load(.duration), time.seconds.isFinite {
                duration = elapsed(time.seconds)
            }
        }
    }
}
