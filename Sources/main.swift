import AppKit
import Carbon.HIToolbox
import SwiftUI
import UserNotifications

@MainActor
private final class TodoApplication: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let board = TodoBoard()
    private var panel: IslandPanel?
    private var memoKey: EventHotKeyRef?
    private var hotkey: EventHotKeyRef?
    private var hotkeyHandler: EventHandlerRef?
    private var localHotkey: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        board.start()
        buildApplicationMenu()
        buildPanel()
        registerHotkey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        board.refresh()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        Notebook.shared.stop()
        if let memoKey { UnregisterEventHotKey(memoKey) }
        if let localHotkey { NSEvent.removeMonitor(localHotkey) }
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let hotkeyHandler { RemoveEventHandler(hotkeyHandler) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        Task { @MainActor in
            self.showPanel()
            if let item = self.board.todos.first(where: { "todo." + $0.id.uuidString == identifier }) {
                self.board.module = item.schedule == nil ? .tasks : .calendar
                if let event = item.schedule { self.board.show(event.start) }
            }
        }
        completionHandler()
    }

    private var islandScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private func buildPanel() {
        guard let screen = islandScreen else { return }
        panel = IslandPanel(board: board, screen: screen)
        panel?.startTracking()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard let screen = islandScreen else { return }
        if let panel { panel.relocate(to: screen) }
        else { buildPanel() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        panel?.didResignActive()
    }

    private func buildApplicationMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "待办提醒")
        applicationMenu.addItem(withTitle: "退出待办提醒", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = applicationMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func registerHotkey() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let app = Unmanaged<TodoApplication>.fromOpaque(context).takeUnretainedValue()
                var key = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr
                    else { return OSStatus(eventNotHandledErr) }
                let memo = key.id == 2
                Task { @MainActor in
                    if memo {
                        if app.panel == nil { app.buildPanel() }
                        app.panel?.expand(tool: .memo)
                        NotificationCenter.default.post(name: .quickMemo, object: nil)
                    } else { app.toggle() }
                }
                return noErr
            },
            1, &event, context, &hotkeyHandler
        )
        guard handlerStatus == noErr else {
            board.hotkeyAvailable = false
            return
        }
        if RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | shiftKey),
            EventHotKeyID(signature: 0x544F444F, id: 2), GetApplicationEventTarget(), 0, &memoKey) != noErr {
            Notebook.shared.error = "⌃⇧M 已被占用，请从灵动岛打开备忘录。"
        }
        let identifier = EventHotKeyID(signature: 0x544F444F, id: 1)
        let status = RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(controlKey | shiftKey), identifier,
            GetApplicationEventTarget(), 0, &hotkey
        )
        board.hotkeyAvailable = status == noErr
        // Some input methods send the key directly to the active app instead of Carbon.
        if board.hotkeyAvailable {
            localHotkey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(kVK_Space),
                      event.modifierFlags.intersection([.control, .shift, .command, .option]) == [.control, .shift]
                else { return event }
                if !event.isARepeat { self?.toggle() }
                return nil
            }
        }
    }

    private func toggle() {
        if panel?.isOpen == true { panel?.collapse() }
        else { showPanel() }
    }

    private func showPanel() {
        board.refresh()
        if panel == nil { buildPanel() }
        panel?.expand()
    }
}

private let usage = """
待办提醒批量导入

写入待办 <文件路径或 ->
使用 - 从标准输入读取。支持 UTF-8、每行一项的文本或 JSON 数组。

[{"title":"整理会议纪要","priority":"high"}]
优先级可用 high、normal、low，默认 normal。日程同时填写 startAt、endAt。可选 remindAt，使用带时区的 ISO 8601 日期时间。
"""

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--import":
    guard arguments.count == 2 else {
        fputs(usage + "\n", stderr)
        exit(2)
    }
    do {
        let data = try arguments[1] == "-"
            ? FileHandle.standardInput.readToEnd() ?? Data()
            : Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let batch = try TodoImport.parse(data)
        try TodoStorage().change { $0.append(contentsOf: batch) }
        print("已写入 \(batch.count) 项事项。")
    } catch {
        fputs("导入失败。\(error.localizedDescription)\n", stderr)
        exit(1)
    }
case "--help", "-h":
    print(usage)
default:
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TodoApplication()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
