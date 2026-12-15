import AppKit
import QuartzCore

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

    // The inner layout must be full-sized even while the outer mask is opening.
    // Check the compositor separately to catch instant jumps and stale completions.
    static func samples(_ window: NSWindow, count: Int) async -> [(height: CGFloat, opacity: Float, top: CGFloat)] {
        var values: [(CGFloat, Float, CGFloat)] = []
        for _ in 0..<count {
            try? await Task.sleep(for: .milliseconds(16))
            guard window.isVisible, let layer = window.contentView?.layer,
                  let mask = (layer.mask as? CAShapeLayer)?.presentation(),
                  let bounds = mask.path?.boundingBoxOfPath else { continue }
            let top = layer.isGeometryFlipped ? bounds.minY : layer.bounds.height - bounds.maxY
            values.append((bounds.height, mask.opacity, top))
        }
        return values
    }

    static func run() async -> [String] {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens[0]
        let layout = IslandLayout(screen: screen)
        var live = false
        let board = TodoBoard()
        let panel = IslandPanel(board: board, screen: screen,
                                recordingActive: { live }, toggleAudio: { live.toggle() })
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
            ("center", [mid], .compact),
            ("left", [left, down], .meetings),
            ("right", [right, down], .tasks),
            ("center-left", [mid, left, down], .meetings),
            ("center-right", [mid, right, down], .tasks),
            ("diagonal-left", [mid, diagonalLeft, down], .meetings),
            ("diagonal-right", [mid, diagonalRight, down], .tasks),
            ("across", [left, mid, mid, mid, right, down], .tasks),
            ("reverse", [right, left, right, left, down], .meetings),
            ("fresh-center", [mid], .compact)
        ]
        var time = 0.0
        var failures: [String] = []
        for (name, path, expected) in samples {
            if name == "fresh-center" {
                // A full exit resets the selection. Returning mid-animation keeps it.
                try? await Task.sleep(for: .milliseconds(280))
                time += 0.28
                if preview.isVisible { failures.append("previous preview still visible") }
            }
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
        // The final 10 ms gap above is deliberately shorter than the exit.
        // Wait for the window to actually leave before checking a fresh session.
        try? await Task.sleep(for: .milliseconds(280))
        if preview.isVisible { failures.append("exit left a visible window") }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.track(left, at: time + 1)
        let enter = await Self.samples(preview, count: 19)
        let full = layout.frame(.meetings).height
        if !enter.contains(where: { $0.opacity > 0 && $0.opacity < 1 })
            || enter.contains(where: { abs($0.top) > 1 })
            || zip(enter, enter.dropFirst()).contains(where: { $1.height + 1 < $0.height })
            || (!reduced && !enter.contains(where: { $0.height > layout.barHeight && $0.height < full - 1 })) {
            failures.append("reveal skipped, detached or reversed")
        }

        panel.track(outside, at: time + 2)
        panel.track(outside, at: time + 2.2)
        let leaving = await Self.samples(preview, count: 4)
        if !preview.ignoresMouseEvents || !leaving.contains(where: { $0.opacity > 0 && $0.opacity < 1 }) {
            failures.append("exit did not fade or blocked clicks")
        }
        panel.track(mid, at: time + 2.28)
        panel.track(diagonalRight, at: time + 2.32)
        let resumed = await Self.samples(preview, count: 20)
        if panel.visiblePreview != .tasks || preview.ignoresMouseEvents
            || resumed.last?.opacity != 1 || (resumed.last?.height ?? 0) < full - 1
            || zip(resumed, resumed.dropFirst()).contains(where: { $1.height + 1 < $0.height }) {
            failures.append("interrupted exit lost or collapsed the preview")
        }

        panel.expand(fromPointer: true)
        guard let editor = NSApp.windows.first(where: { $0.title == "待办灵动岛" }) else {
            return failures + ["editor missing"]
        }
        let opening = await Self.samples(editor, count: 23)
        if preview.isVisible || !panel.isOpen || opening.last?.opacity != 1
            || opening.contains(where: { abs($0.top) > 1 || $0.height < full - 1 }) {
            failures.append("editor did not continue from preview")
        }
        func tap(_ x: Double, _ y: Double) {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: editor.frame.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: true)
            editor.sendEvent(event(.leftMouseDown))
        }
        do {
            try board.importBatch("整理素材\n确认剪辑时间")
            if board.count(.active) != 2 { failures.append("direct import failed") }
        } catch { failures.append(error.localizedDescription) }
        try? await Task.sleep(for: .milliseconds(350))
        for (x, module) in [(500.0, PlannerModule.audio), (445, .notes), (340, .calendar), (390, .tasks)] {
            tap(x, layout.barHeight + 26)
            try? await Task.sleep(for: .milliseconds(400))
            if board.module != module || live { failures.append("navigation failed: " + module.rawValue) }
        }
        board.module = .tasks
        try? await Task.sleep(for: .milliseconds(300))
        tap(44, layout.barHeight + 90)
        try? await Task.sleep(for: .milliseconds(125))
        if board.count(.done) != 1 { failures.append("completion not saved") }
        try? await Task.sleep(for: .milliseconds(125))
        try? await Task.sleep(for: .milliseconds(370))
        tap(44, layout.barHeight + 90)
        try? await Task.sleep(for: .milliseconds(650))
        if board.count(.done) != 2 { failures.append("second row did not move up") }
        let persisted = (try? TodoStorage().read()) ?? []
        if persisted.count != 2 || persisted.contains(where: { $0.completedAt == nil }) {
            failures.append("completion timestamp missing")
        }
        let sample = Todo(title: "含,逗号和\"引号\"", priority: .high, state: .done)
        let csv = TaskExport.csv(persisted + [sample])
        if !csv.contains("未记录") || !csv.contains("含,逗号和\"\"引号\"\"") || !csv.contains("完成时间") {
            failures.append("CSV export failed")
        }
        tap(153, layout.barHeight + 26)
        try? await Task.sleep(for: .milliseconds(340))
        tap(44, layout.barHeight + 90)
        try? await Task.sleep(for: .milliseconds(350))
        if board.count(.active) != 1 { failures.append("restore completed task failed") }
        if board.todos.contains(where: { $0.state == .active && $0.completedAt != nil }) {
            failures.append("restore kept completion timestamp")
        }
        for text in ["随手记一\n第二行", "随手记二"] {
            NotificationCenter.default.post(name: .quickMemo, object: nil)
            try? await Task.sleep(for: .milliseconds(250))
            guard let input = editor.firstResponder as? NSTextView, !input.isFieldEditor else {
                return failures + ["memo did not receive focus: \(String(describing: editor.firstResponder)) key=\(editor.isKeyWindow) files=\(Notebook.shared.files.count)"]
            }
            input.insertText(text, replacementRange: input.selectedRange())
            try? await Task.sleep(for: .milliseconds(150))
        }
        let saved = Notebook().files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        if saved != ["随手记二", "随手记一\n第二行"] { failures.append("memo autosave failed") }
        tap(175, layout.barHeight + 77)
        try? await Task.sleep(for: .milliseconds(260))
        if let input = editor.firstResponder as? NSTextView, input.string == "随手记一\n第二行" {
            input.insertText("追加", replacementRange: NSRange(location: input.string.utf16.count, length: 0))
            try? await Task.sleep(for: .milliseconds(150))
            let contents = Notebook().files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            if !contents.contains("随手记一\n第二行追加") || !contents.contains("随手记二") {
                failures.append("tab edits crossed notes")
            }
        } else { failures.append("tab selection failed") }
        tap(495, layout.barHeight + 77)
        try? await Task.sleep(for: .milliseconds(250))
        guard let field = editor.firstResponder as? NSTextView, field.isFieldEditor else {
            return failures + ["note name field missing: \(String(describing: editor.firstResponder))"]
        }
        field.insertText("工作计划", replacementRange: field.selectedRange())
        try? await Task.sleep(for: .milliseconds(120))
        tap(504, layout.barHeight + 77)
        try? await Task.sleep(for: .milliseconds(300))
        do {
            let book = Notebook.shared
            guard let url = book.files.first, book.title(for: url) == "工作计划" else {
                return failures + ["note creation failed"]
            }
            try "独立正文".write(to: url, atomically: true, encoding: .utf8)
            try book.name(url, "项目计划")
            let check = Notebook()
            if check.title(for: url) != "项目计划" || check.files.count != 3 {
                failures.append("named notes not persisted")
            }
        } catch { failures.append(error.localizedDescription) }
        panel.collapse()
        let closing = await Self.samples(editor, count: 18)
        if editor.isVisible || !closing.contains(where: { $0.opacity > 0 && $0.opacity < 1 }) {
            failures.append("editor failed to dismiss smoothly")
        }
        panel.track(outside, at: time + 4)
        for offset in [-90.0, 90.0] {
            time += 5
            panel.track(mid, at: time)
            let point = NSPoint(x: mid.x + offset, y: layout.top - layout.barHeight - 30)
            panel.track(point, at: time + 0.05)
            try? await Task.sleep(for: .milliseconds(400))
            guard panel.visiblePreview == .compact, preview.frame.contains(point) else {
                return failures + ["shortcut row moved or closed"]
            }
            var location = preview.convertPoint(fromScreen: point)
            func click(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: preview.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            let downEvent = click(.leftMouseDown)
            let upEvent = click(.leftMouseUp)
            NSApp.postEvent(upEvent, atStart: true)
            preview.sendEvent(downEvent)
            try? await Task.sleep(for: .milliseconds(450))
            if offset < 0 {
                panel.track(outside, at: time + 0.6)
                try? await Task.sleep(for: .milliseconds(350))
                guard live, !panel.isOpen, panel.visiblePreview == .live, preview.frame == layout.frame(.live)
                else { return failures + ["persistent recording badge missing"] }
                location = preview.convertPoint(fromScreen: right)
                NSApp.postEvent(click(.leftMouseUp), atStart: true)
                preview.sendEvent(click(.leftMouseDown))
                try? await Task.sleep(for: .milliseconds(100))
                panel.track(outside, at: time + 1)
                if live || panel.visiblePreview != nil { failures.append("badge click did not stop") }
                try? await Task.sleep(for: .milliseconds(350))
                continue
            }
            if editor.frame != layout.frame(.memo) { failures.append("unexpected memo size") }
            let focused = (editor.firstResponder as? NSTextView)?.isFieldEditor == false
            if !panel.isOpen || focused != (offset > 0) || Notebook.shared.recorder != nil {
                failures.append("shortcut routing failed at \(offset), open=\(panel.isOpen), focus=\(focused), responder=\(String(describing: editor.firstResponder))")
            }
            panel.collapse()
            panel.track(outside, at: time + 1)
            try? await Task.sleep(for: .milliseconds(350))
        }
        return failures
    }
}
