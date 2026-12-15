import SwiftUI
import AVFoundation

@MainActor
final class Notebook: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = Notebook()
    private let root = TodoStorage().directory
    var notes: URL { root.appendingPathComponent("备忘录") }
    var audio: URL { root.appendingPathComponent("录音") }
    private var titlesURL: URL { notes.appendingPathComponent("便签名称.json") }
    @Published private(set) var titles: [String: String] = [:]
    var lastNote: URL?

    func title(for url: URL) -> String {
        if let title = titles[url.lastPathComponent] { return title }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return String((text.split(separator: "\n").first ?? "未命名便签").prefix(32))
    }

    func name(_ url: URL, _ title: String) throws {
        var updated = try readTitles()
        updated[url.lastPathComponent] = title
        try JSONEncoder().encode(updated).write(to: titlesURL, options: .atomic)
        titles = updated
    }

    private func readTitles() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: titlesURL.path) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: titlesURL))
    }

    func createNote(named title: String) throws -> URL {
        let url = try newFile(in: notes, ext: "txt")
        try name(url, title)
        try Data().write(to: url, options: .withoutOverwriting)
        files.insert(url, at: 0)
        return url
    }

    @Published var noteStatus = "自动保存"
    @Published var files: [URL] = []
    @Published var clips: [URL] = []
    @Published var error = ""
    @Published var requesting = false
    @Published private(set) var recorder: AVAudioRecorder?

    override init() {
        super.init()
        reload()
    }

    func reload() {
        do {
            files = try list(notes, "txt")
            clips = try list(audio, "m4a").filter { $0 != recorder?.url }
            titles = try readTitles()
        } catch { self.error = error.localizedDescription }
    }

    private func list(_ folder: URL, _ ext: String) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
        return urls.filter { $0.pathExtension == ext }.map {
            ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    func newFile(in folder: URL, ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = formatter.string(from: Date()) + " " + UUID().uuidString
        return folder.appendingPathComponent(name).appendingPathExtension(ext)
    }

    func toggleRecording() {
        if recorder != nil { stop(); return }
        guard !requesting else { return }
        requesting = true
        error = ""
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            requesting = false
            guard granted else {
                error = "请在系统设置 → 隐私与安全性 → 麦克风中允许「待办提醒」录音。"
                return
            }
            do {
                let url = try newFile(in: audio, ext: "m4a")
                let device = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
                device.delegate = self
                guard device.record() else {
                    device.deleteRecording()
                    error = "录音启动失败，请检查麦克风输入设备。"
                    return
                }
                recorder = device
            } catch { self.error = error.localizedDescription }
        }
    }

    @objc func stop() {
        recorder?.stop()
        recorder = nil
        reload()
    }

    nonisolated func audioRecorderDidFinishRecording(_ device: AVAudioRecorder, successfully ok: Bool) {
        Task { @MainActor in
            if self.recorder === device { self.stop() }
            if !ok { self.error = "录音异常结束，请检查录音文件和磁盘空间。" }
        }
    }
}

struct NotebookView: View {
    @ObservedObject var book: Notebook
    @State private var selected: URL?
    @State private var draft = ""
    @Binding var unsaved: Bool
    @FocusState private var editing: Bool
    @FocusState private var naming: Bool
    @State private var nameInput = ""
    @State private var nameForm = false
    @State private var renaming = false
    @State private var editorID = UUID()

    private func beginName(rename: Bool) {
        guard !unsaved else { return }
        renaming = rename
        nameInput = rename ? selected.map(book.title(for:)) ?? "" : ""
        nameForm = true
        editing = false
    }

    private func confirmName() {
        let name = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            if renaming, let selected {
                try book.name(selected, name)
                nameForm = false
                editing = true
            } else {
                let url = try book.createNote(named: name)
                edit(url)
            }
        } catch { book.error = "便签保存失败。 " + error.localizedDescription }
    }

    private func save(_ value: String) {
        draft = value
        guard selected != nil || !value.isEmpty else { return }
        do {
            let url = try selected ?? book.newFile(in: book.notes, ext: "txt")
            try value.write(to: url, atomically: true, encoding: .utf8)
            selected = url
            book.lastNote = url
            if !book.files.contains(url) {
                book.files.insert(url, at: 0)
            }
            book.noteStatus = "已保存"
            unsaved = false
        } catch {
            unsaved = true
            book.error = "保存失败，请重试。 " + error.localizedDescription
        }
    }

    private func edit(_ url: URL?) {
        guard !unsaved else { save(draft); return }
        do {
            draft = try url.map { try String(contentsOf: $0, encoding: .utf8) } ?? ""
            selected = url
            book.lastNote = url
            book.noteStatus = url == nil ? "自动保存" : "已保存"
            nameForm = false
            editing = false
            editorID = UUID()
            history = false
        } catch { book.error = error.localizedDescription }
    }

    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var history = false
    private var writing: Bool { !history }

    @ViewBuilder private var toolbar: some View {
        if nameForm {
            HStack {
                Image(systemName: "note.text").foregroundStyle(.yellow)
                TextField("便签名称", text: $nameInput)
                    .textFieldStyle(.plain).focused($naming).onSubmit(confirmName)
                    .task {
                        try? await Task.sleep(for: .milliseconds(80))
                        if !Task.isCancelled { naming = true }
                    }
                Button("取消") { nameForm = false; editing = writing }.buttonStyle(.plain)
                Button(renaming ? "保存" : "创建", action: confirmName)
                    .disabled(nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.frame(height: 28)
        } else {
            HStack(spacing: 12) {
                Button {
                    history.toggle()
                    book.noteStatus = history ? "共 \(book.files.count) 条" : selected == nil ? "自动保存" : "已保存"
                } label: {
                    Image(systemName: writing ? "list.bullet" : "chevron.left")
                        .frame(width: 22, height: 28)
                }.help(writing ? "全部便签" : "返回书写")
                if writing {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if selected == nil { Text("随手记").fontWeight(.medium).padding(.horizontal, 6) }
                                ForEach(book.files, id: \.self) { url in
                                    Button { if selected != url { edit(url) } } label: {
                                        Text(book.title(for: url)).lineLimit(1).frame(maxWidth: 114)
                                            .padding(.horizontal, 10).frame(height: 28)
                                            .foregroundStyle(selected == url ? Color.yellow : .secondary)
                                            .background(selected == url ? Color.yellow.opacity(0.14) : .white.opacity(0.06), in: Capsule())
                                    }.id(url).contextMenu {
                                        Button("重命名") { edit(url); if selected == url { beginName(rename: true) } }
                                    }
                                }
                            }
                        }.onChange(of: selected, initial: true) {
                            if let selected { proxy.scrollTo(selected, anchor: .center) }
                        }
                    }
                    if selected != nil {
                        Button { beginName(rename: true) } label: { Image(systemName: "pencil") }.help("重命名当前便签")
                    }
                } else {
                    Text("全部便签")
                    Spacer()
                    Button { NSWorkspace.shared.open(book.notes) } label: { Image(systemName: "folder") }
                        .help("在访达中打开")
                }
                if unsaved { Button("重试保存") { save(draft) } }
                Button { beginName(rename: false) } label: {
                    Label("新建便签", systemImage: "plus").fixedSize()
                }.keyboardShortcut("n").disabled(unsaved)
            }.font(.system(size: 13, weight: .medium)).buttonStyle(.plain).foregroundStyle(.yellow)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            toolbar
            Divider()
            ZStack(alignment: .topLeading) {
                if writing {
                    if draft.isEmpty {
                        Text("记点什么…").foregroundStyle(.secondary).padding(.leading, 5)
                    }
                    TextEditor(text: Binding(get: { draft }, set: save))
                        .focused($editing).scrollContentBackground(.hidden).scrollIndicators(.hidden)
                        .lineSpacing(5).tint(.yellow).id(editorID)
                        .task(id: editorID) {
                            try? await Task.sleep(for: .milliseconds(85))
                            if !Task.isCancelled && !nameForm { editing = true }
                        }
                        .disabled(nameForm)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if book.files.isEmpty { Text("暂无备忘录").foregroundStyle(.secondary) }
                            ForEach(book.files, id: \.self) { url in
                                MemoRow(url: url, title: book.titles[url.lastPathComponent], current: selected == url ? draft : nil) { edit(url) }
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
            }.font(.system(size: 16)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 17)
        .animation(reduce ? nil : .smooth(duration: 0.18), value: writing)
        .onAppear {
            book.reload()
            if let url = book.lastNote, book.files.contains(url) { edit(url) }
            else { book.noteStatus = "自动保存" }
        }
        .onChange(of: writing) { if !writing { editing = false } }
        .onReceive(NotificationCenter.default.publisher(for: .quickMemo)) { _ in edit(nil) }
        .onReceive(NotificationCenter.default.publisher(for: .focusPlanner)) { _ in if nameForm { naming = true } else { editing = writing } }
    }
}

struct RecordControl: View {
    @ObservedObject var book: Notebook
    var body: some View {
        Button(action: book.toggleRecording) {
            if let recorder = book.recorder {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = Int(recorder.currentTime)
                    Label(String(format: "%02d:%02d", seconds / 60, seconds % 60), systemImage: "stop.circle.fill")
                        .monospacedDigit().foregroundStyle(.red)
                }
            } else {
                Label(book.requesting ? "授权中" : "录音", systemImage: "mic.fill")
            }
        }.buttonStyle(.plain).disabled(book.requesting)
            .help(book.recorder == nil ? "开始麦克风录音" : "停止并保存录音")
    }
}
