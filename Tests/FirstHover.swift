import AppKit

// Drive the real panel with deterministic timestamps instead of the system pointer.
@main @MainActor
struct FirstHover {
    static func main() {
        let root = Bundle.main.bundleURL.deletingLastPathComponent()
        setenv("TODO_REMINDER_HOME", root.appendingPathComponent("isolated").path, 1)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let failures = await run()
            try! (failures.isEmpty ? "PASS\n" : failures.joined(separator: "\n") + "\n")
                .write(to: root.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            app.terminate(nil)
        }
        app.run()
    }

    // The panel can be at its final height while SwiftUI still paints a short
    // strip halfway down the window. Check both painted edges, not just NSWindow.
    static func coversHeight(_ window: NSWindow, expected: NSRect) -> Bool {
        guard window.frame == expected, let view = window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: image)
        let x = image.pixelsWide / 2
        return [1, image.pixelsHigh - 2].allSatisfy { y in
            (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9
        }
    }

    static func run() async -> [String] {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens[0]
        let layout = IslandLayout(screen: screen)
        let panel = IslandPanel(board: TodoBoard(), screen: screen)
        guard let preview = NSApp.windows.first(where: { $0.title == "灵动岛预览" }) else {
            return ["preview window missing"]
        }
        let mid = NSPoint(x: layout.centerX, y: layout.top - 15)
        let left = NSPoint(x: mid.x - layout.cutout / 2 - 55, y: mid.y)
        let right = NSPoint(x: mid.x + layout.cutout / 2 + 55, y: mid.y)
        let diagonalLeft = NSPoint(x: left.x, y: layout.top - layout.barHeight - 12)
        let diagonalRight = NSPoint(x: right.x, y: diagonalLeft.y)
        let down = NSPoint(x: mid.x, y: mid.y - 65)
        let outside = NSPoint(x: mid.x, y: mid.y - 300)
        let samples: [(String, [NSPoint], IslandMode)] = [
            ("left", [left, down], .meetings),
            ("right", [right, down], .tasks),
            ("center-left", [mid, left, down], .meetings),
            ("center-right", [mid, right, down], .tasks),
            ("diagonal-left", [mid, diagonalLeft, down], .meetings),
            ("diagonal-right", [mid, diagonalRight, down], .tasks),
            ("across", [left, mid, mid, mid, right, down], .tasks),
            ("reverse", [right, left, right, left, down], .meetings),
            ("center", [mid], .compact)
        ]
        var time = 0.0
        var failures: [String] = []
        for (name, path, expected) in samples {
            var entered = false
            for i in 0..<9 {
                let point = path[min(i, path.count - 1)]
                panel.track(point, at: time)
                let firstDetail = !entered && [left, right, diagonalLeft, diagonalRight].contains(point)
                entered = entered || firstDetail
                if panel.visiblePreview == nil || (entered && panel.visiblePreview == .compact) {
                    failures.append("\(name) collapsed at sample \(i)")
                    break
                }
                time += 0.055
                if firstDetail {
                    for frame in 1...4 {
                        try? await Task.sleep(for: .milliseconds(12))
                        if !coversHeight(preview, expected: layout.frame(expected)) {
                            failures.append("\(name) detached or shrank on frame \(frame)")
                            break
                        }
                    }
                } else {
                    try? await Task.sleep(for: .milliseconds(55))
                }
            }
            if panel.visiblePreview != expected { failures.append("\(name) missed \(expected)") }
            panel.track(outside, at: time)
            time += 0.22
            panel.track(outside, at: time)
            if panel.visiblePreview != nil { failures.append("\(name) failed to hide") }
            time += 0.01
            try? await Task.sleep(for: .milliseconds(10))
        }
        return failures
    }
}
