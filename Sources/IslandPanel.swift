import AppKit
import SwiftUI

@MainActor
private final class IslandWindow: NSPanel {
    var dismissIsland: (() -> Void)?
    override var canBecomeKey: Bool { dismissIsland != nil }
    override var canBecomeMain: Bool { canBecomeKey }
    override func cancelOperation(_ sender: Any?) { dismissIsland?() }

    // Use the menu bar on either side of the physical camera.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    init<V: View>(frame: NSRect, content: V, interactive: Bool) {
        super.init(contentRect: frame, styleMask: interactive ? [.borderless] : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = interactive ? "待办灵动岛" : "灵动岛预览"
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        let host = IslandHost(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        contentView = host
        setFrame(frame, display: false)
    }
}

private final class IslandHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class IslandPanel {
    private let model: IslandState
    private let board: TodoBoard
    private let preview: IslandWindow
    private let editor: IslandWindow
    private var tracker: Timer?
    private var outsideSince: TimeInterval?
    private var waitForExit = false
    private var keyboardSession = false
    private var summaryItems: [Todo] = []

    var isOpen: Bool { editor.isVisible }
    var visiblePreview: IslandMode? { preview.isVisible ? model.mode : nil }

    init(board: TodoBoard, screen: NSScreen) {
        self.board = board
        let layout = IslandLayout(screen: screen)
        model = IslandState(layout: layout, items: board.todos)
        preview = IslandWindow(frame: layout.frame(.compact), content: IslandPreview(island: model), interactive: false)
        editor = IslandWindow(frame: layout.frame(.open), content: IslandEditor(island: model, board: board), interactive: true)
        model.toggle = { [weak self] in
            guard let self else { return }
            if self.isOpen { self.collapse() } else { self.expand(fromPointer: true) }
        }
        editor.dismissIsland = { [weak self] in self?.collapse() }
    }

    func startTracking() {
        guard tracker == nil else { return }
        // A hidden window receives no tracking events. Check the cursor position only;
        // no invisible overlay intercepts clicks and no input monitoring permission is needed.
        let timer = Timer(timeInterval: 0.055, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.track(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime)
            }
        }
        timer.tolerance = 0.012
        RunLoop.main.add(timer, forMode: .default)
        tracker = timer
    }

    deinit { tracker?.invalidate() }

    func relocate(to screen: NSScreen) {
        let layout = IslandLayout(screen: screen)
        guard layout != model.layout else { return }
        waitForExit = false
        model.layout = layout
        if preview.isVisible { resizePreview() }
        editor.setFrame(model.layout.frame(.open), display: isOpen)
    }

    func expand(fromPointer: Bool = false) {
        let selection = visiblePreview ?? .compact
        hidePreview()
        outsideSince = nil
        keyboardSession = !fromPointer && !editor.frame.contains(NSEvent.mouseLocation)
        board.refresh()
        NSApp.activate()
        editor.makeKeyAndOrderFront(nil)
        if fromPointer {
            NotificationCenter.default.post(name: .previewSelection, object: selection)
        }
        NotificationCenter.default.post(name: .focusPlanner, object: nil)
    }

    func didResignActive() {
        if keyboardSession { collapse() }
    }

    func collapse() {
        guard isOpen else { return }
        waitForExit = model.layout.trigger.contains(NSEvent.mouseLocation)
        outsideSince = nil
        keyboardSession = false
        NotificationCenter.default.post(name: .hidePlanner, object: nil)
        editor.orderOut(nil)
        if NSApp.isActive { NSApp.deactivate() }
    }

    private func hidePreview() {
        if preview.isVisible { preview.orderOut(nil) }
        // A hidden panel must never replay a closing animation on the next hover.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { model.mode = .compact }
        outsideSince = nil
    }

    func track(_ point: NSPoint, at time: TimeInterval) {
        if isOpen {
            let inside = editor.frame.contains(point)
                || editor.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(point) }) == true
            if inside {
                keyboardSession = false
                outsideSince = nil
            } else if !keyboardSession && NSEvent.pressedMouseButtons == 0 {
                if departed(at: time) { collapse() }
            }
            return
        }

        let trigger = model.layout.trigger
        if waitForExit {
            if !trigger.contains(point) { waitForExit = false }
            return
        }
        if !preview.isVisible {
            guard trigger.contains(point) else { return }
            refreshSummary()
            // Reserve the entire destination before the first visible frame. The
            // pointer may already be in the list by the next sample.
            model.mode = model.layout.previewMode(at: point, current: .compact)
            preview.setFrame(model.frame, display: true)
            preview.orderFrontRegardless()
            outsideSince = nil
            return
        }
        let desired = model.layout.previewMode(at: point, current: model.mode)
        let destination = model.layout.frame(desired, rows: model.summary.previewRows)
        guard destination.contains(point) || trigger.contains(point) else {
            if departed(at: time) { hidePreview() }
            return
        }
        outsideSince = nil
        if summaryItems != board.todos || Int(model.summary.now.timeIntervalSince1970 / 60) != Int(Date().timeIntervalSince1970 / 60) {
            refreshSummary()
            resizePreview()
        }
        if desired != model.mode {
            model.mode = desired
            resizePreview()
        }
    }

    private func departed(at time: TimeInterval) -> Bool {
        if let outsideSince { return time - outsideSince >= 0.13 }
        outsideSince = time
        return false
    }

    private func refreshSummary() {
        summaryItems = board.todos
        model.summary = IslandSummary(items: summaryItems, now: Date())
    }

    private func resizePreview() {
        let target = model.frame
        guard target != preview.frame else { return }
        preview.setFrame(target, display: true)
        preview.invalidateShadow()
    }
}
