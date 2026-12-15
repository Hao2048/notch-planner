import AppKit
import SwiftUI
import QuartzCore

// The hosting view always lays out at its final size. Only this outer layer
// reveals the content, so a transition never moves the header or scales text.
private final class IslandCanvas: NSView {
    override var isFlipped: Bool { true }
    let reveal = CAShapeLayer()

    init(host: NSView, size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        reveal.fillColor = NSColor.black.cgColor
        reveal.opacity = 0
        layer?.mask = reveal
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("IslandCanvas is created in code") }
}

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
        contentView = IslandCanvas(host: host, size: frame.size)
        setFrame(frame, display: false)
    }

    private(set) var isPresented = false
    private var sequence = 0

    // Read what is actually on screen when an animation is interrupted.
    var revealedSize: CGSize {
        guard let canvas = contentView as? IslandCanvas else { return .zero }
        let mask = canvas.reveal
        return (mask.presentation()?.path ?? mask.path)?.boundingBoxOfPath.size ?? .zero
    }

    func present(_ frame: NSRect, layout: IslandLayout, from source: CGSize? = nil) {
        guard !isPresented || self.frame != frame else { return }
        let start = isVisible ? revealedSize : source
        isPresented = true
        ignoresMouseEvents = false
        if self.frame != frame { setFrame(frame, display: false) }
        contentView?.layoutSubtreeIfNeeded()
        animateReveal(layout: layout, start: start)
        if !isVisible { orderFrontRegardless() }
    }

    func dismiss(layout: IslandLayout, crossfade: Bool = false) {
        guard isPresented else { return }
        isPresented = false
        // During the exit, the window is only a visual; clicks go through to the desktop.
        ignoresMouseEvents = true
        animateReveal(layout: layout, start: revealedSize, crossfade: crossfade)
    }

    private func animateReveal(layout: IslandLayout, start: CGSize?, crossfade: Bool = false) {
        guard let canvas = contentView as? IslandCanvas else { return }
        let mask = canvas.reveal
        let opening = isPresented
        let full = frame.size
        let attached = layout.cutout > 0
        let resting = CGSize(width: attached ? layout.cutout : 96,
                             height: attached ? layout.barHeight - 4 : 20)
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fadeOnly = reducedMotion || crossfade
        let initial = start.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? resting
        let oldOpacity = isVisible ? (mask.presentation()?.opacity ?? mask.opacity) : 0
        let duration: CFTimeInterval = fadeOnly ? 0.12 : opening ? (canBecomeKey ? 0.30 : 0.24) : 0.18

        func outline(_ size: CGSize) -> CGPath {
            let path = IslandShape(attached: attached).path(in: CGRect(origin: .zero, size: size)).cgPath
            var shift = CGAffineTransform(translationX: (full.width - size.width) / 2, y: 0)
            return path.copy(using: &shift) ?? path
        }

        let first = outline(reducedMotion ? full : initial)
        // During handoff to the editor, fade the preview at its current extent.
        let last = crossfade ? first : outline(opening || reducedMotion ? full : resting)
        sequence += 1
        let current = sequence
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.removeAllAnimations()
        mask.frame = canvas.bounds
        mask.path = last
        mask.opacity = opening ? 1 : 0
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.sequence == current else { return }
                if self.isPresented { self.invalidateShadow() }
                else { self.orderOut(nil) }
            }
        }
        if !fadeOnly {
            let shape = CABasicAnimation(keyPath: "path")
            shape.fromValue = first
            shape.toValue = last
            shape.duration = duration
            shape.timingFunction = opening
                ? CAMediaTimingFunction(controlPoints: 0.2, 0.84, 0.28, 1)
                : CAMediaTimingFunction(controlPoints: 0.42, 0, 0.66, 1)
            mask.add(shape, forKey: "outline")
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = oldOpacity
        fade.toValue = mask.opacity
        fade.duration = opening ? min(duration, 0.135) : duration
        fade.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
        mask.add(fade, forKey: "fade")
        CATransaction.commit()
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
    private let recordingActive: @MainActor () -> Bool
    private var tracker: Timer?
    private var outsideSince: TimeInterval?
    private var waitForExit = false
    private var resumingAtCenter = false
    private var keyboardSession = false
    private var summaryItems: [Todo] = []

    var isOpen: Bool { editor.isPresented }
    var visiblePreview: IslandMode? { preview.isPresented ? model.mode : nil }

    init(board: TodoBoard, screen: NSScreen,
         recordingActive: @escaping @MainActor () -> Bool = { Notebook.shared.recorder != nil || Notebook.shared.requesting },
         toggleAudio: @escaping @MainActor () -> Void = { Notebook.shared.toggleRecording() }) {
        self.recordingActive = recordingActive
        self.board = board
        let layout = IslandLayout(screen: screen)
        model = IslandState(layout: layout, items: board.todos)
        preview = IslandWindow(frame: layout.frame(.compact), content: IslandPreview(island: model), interactive: false)
        editor = IslandWindow(frame: layout.frame(.open), content: IslandEditor(island: model, board: board), interactive: true)
        model.resizeEditor = { [weak self] in
            guard let self, self.isOpen else { return }
            self.editor.present(self.model.editorFrame, layout: self.model.layout)
        }
        model.openTool = { [weak self] tool in
            guard let self else { return }
            if tool == .recording {
                let stopping = self.recordingActive()
                toggleAudio()
                if !stopping {
                    self.collapse()
                    self.model.mode = .live
                    self.resizePreview()
                }
            } else { self.expand(fromPointer: true, tool: tool) }
        }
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
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.track(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime)
            }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .default)
        tracker = timer
    }

    deinit { tracker?.invalidate() }

    func relocate(to screen: NSScreen) {
        let layout = IslandLayout(screen: screen)
        guard layout != model.layout else { return }
        waitForExit = false
        model.layout = layout
        if preview.isPresented { resizePreview() }
        if isOpen { editor.present(model.editorFrame, layout: layout) }
    }

    func expand(fromPointer: Bool = false, tool: IslandTool? = nil) {
        let selection = visiblePreview ?? .compact
        let source = preview.isPresented ? preview.revealedSize : nil

        let target = model.editorFrame
        outsideSince = nil
        keyboardSession = !fromPointer && !target.contains(NSEvent.mouseLocation)
        board.refresh()
        NSApp.activate()
        editor.present(target, layout: model.layout, from: source)
        editor.makeKeyAndOrderFront(nil)
        preview.dismiss(layout: model.layout, crossfade: true)
        if let tool {
            NotificationCenter.default.post(name: .previewSelection, object: tool)
        } else if fromPointer {
            NotificationCenter.default.post(name: .previewSelection, object: selection)
        }
        NotificationCenter.default.post(name: .focusPlanner, object: nil)
    }

    func didResignActive() {
        if keyboardSession && NSApp.modalWindow == nil { collapse() }
    }

    func collapse() {
        guard isOpen else { return }
        waitForExit = model.layout.trigger.contains(NSEvent.mouseLocation)
        outsideSince = nil
        keyboardSession = false
        NotificationCenter.default.post(name: .hidePlanner, object: nil)
        editor.dismiss(layout: model.layout)
        if NSApp.isActive { NSApp.deactivate() }
    }

    func track(_ point: NSPoint, at time: TimeInterval) {
        if isOpen {
            guard NSApp.modalWindow == nil else { return }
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

        if recordingActive() {
            if model.mode != .live || !preview.isPresented {
                model.mode = .live
                resizePreview()
            }
            return
        }
        if model.mode == .live {
            preview.dismiss(layout: model.layout)
            model.mode = .compact
            waitForExit = model.layout.trigger.contains(point)
            if !Notebook.shared.error.isEmpty { expand() }
            return
        }
        let trigger = model.layout.trigger
        if waitForExit {
            if !trigger.contains(point) { waitForExit = false }
            return
        }
        if !preview.isPresented {
            let reversing = preview.isVisible && model.frame.contains(point)
            guard trigger.contains(point) || reversing else { return }
            refreshSummary()
            let wing = model.layout.previewMode(at: point, current: .compact)
            resumingAtCenter = reversing && trigger.contains(point) && wing == .compact
            if reversing {
                // Do not collapse a still-visible list while crossing the camera.
                if wing != .compact { model.mode = wing }
            } else {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { model.mode = wing }
            }
            resizePreview()
            outsideSince = nil
            return
        }
        let hit = model.layout.previewMode(at: point, current: resumingAtCenter ? .compact : model.mode)
        let desired = resumingAtCenter && hit == .compact ? model.mode : hit
        if hit != .compact || !trigger.contains(point) {
            resumingAtCenter = false
        }
        let destination = model.layout.frame(desired, rows: model.summary.previewRows)
        guard destination.contains(point) || trigger.contains(point) else {
            if departed(at: time) { preview.dismiss(layout: model.layout) }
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
        if let outsideSince { return time - outsideSince >= 0.08 }
        outsideSince = time
        return false
    }

    private func refreshSummary() {
        summaryItems = board.todos
        model.summary = IslandSummary(items: summaryItems, now: Date())
    }

    private func resizePreview() {
        preview.present(model.frame, layout: model.layout)
    }
}
