import AppKit

// Preserve the editor and its settings under a second screenshot.
// The base layer can hold camera settings even when there is no editor.
@MainActor
final class EditorStack {
    private struct Layer {
        let editor: Session?
        var settings: NSWindow?
    }

    private var layers = [Layer(editor: nil)]
    var current: Session? { layers.last?.editor }
    var settings: NSWindow? { layers.last?.settings }
    var hasSettings: Bool { layers.contains { $0.settings != nil } }

    func push(_ editor: Session) {
        current?.hide()
        layers.append(Layer(editor: editor))
        editor.show()
    }

    func showSettings(_ window: NSWindow) {
        current?.hide()
        layers[layers.count - 1].settings = window
        window.makeKeyAndOrderFront(nil)
    }

    func closing(_ window: NSWindow) {
        guard let index = layers.firstIndex(where: { $0.settings === window }) else { return }
        layers[index].settings = nil
        if index == layers.count - 1 { current?.show() }
    }

    // Display changes can finish a suspended editor before the foreground one.
    @discardableResult
    func remove(_ editor: Session) -> Bool {
        guard let index = layers.firstIndex(where: { $0.editor === editor }) else { return false }
        let layer = layers.remove(at: index)
        layer.settings?.close()
        guard index == layers.count else { return false }
        if let settings {
            guard !settings.isMiniaturized, (settings as? SettingsWindow)?.collapsed != true else { return true }
            (settings.attachedSheet ?? settings).makeKeyAndOrderFront(nil)
        } else {
            current?.show()
        }
        return true
    }

    func finishAll() {
        for layer in layers.reversed() { layer.editor?.finish() }
    }
}

@MainActor
final class Session: NSObject {
    private let windows: [CaptureWindow]
    private let pasteboard: NSPasteboard
    private var finished = false
    private var handlingCommand = false
    private var choosingDestination = false
    var onFinish: ((String?) -> Void)?

    var filename = Files.name()
    var chooseDestination = Files.chooseDestination
    var onCamera: (() -> Void)?
    var onSettings: (() -> Void)?
    var isPhoto: Bool { windows.first?.overlay.isPhoto == true }

    func selectPhotoArea() {
        guard isPhoto, !finished, !handlingCommand else { return }
        windows.first?.overlay.selectPhotoArea()
    }

    func retake() {
        guard isPhoto, !finished, let onCamera else { return }
        hide()
        onCamera()
    }

    convenience init(images: [(NSScreen, Snapshot)]) {
        self.init(windows: images.map { CaptureWindow(screen: $0.0, snapshot: $0.1) })
    }

    convenience init(photo: CGImage, screen: NSScreen) {
        let snapshot = Snapshot.photo(photo, fitting: screen.visibleFrame.size)
        self.init(windows: [CaptureWindow(screen: screen, snapshot: snapshot, photo: true)])
    }

    init(windows: [CaptureWindow], pasteboard: NSPasteboard = .general) {
        self.windows = windows
        self.pasteboard = pasteboard
        super.init()
        for window in windows {
            window.overlay.onFocus = { [weak self] view in
                for other in self?.windows ?? [] where view !== other.overlay && other.overlay.selection != nil {
                    other.overlay.resetSelection()
                }
            }
            window.overlay.onCommand = { [weak self] command, view in self?.perform(command, in: view) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func show() {
        guard !finished else { return }
        // A nested screenshot can finish while this editor's save panel is still open.
        if choosingDestination {
            NSApp.modalWindow?.makeKeyAndOrderFront(nil)
            return
        }
        NSApp.activate()
        for window in windows { window.orderFrontRegardless() }
        let current = windows.first { $0.frame.contains(NSEvent.mouseLocation) } ?? windows.first
        current?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        NSCursor.arrow.set()
    }
    @objc private func displayChanged() { finish() }
    func finish(_ message: String? = nil) {
        guard !finished else { return }
        finished = true
        hide()
        onFinish?(message)
    }

    private func perform(_ command: Command, in view: Overlay) {
        guard !finished, !handlingCommand else { return }
        handlingCommand = true
        defer { handlingCommand = false }
        do {
            switch command {
            case .settings: onSettings?()
            case .close: finish()
            case .retake: retake()
            case .copy:
                try Files.copy(view.result(), to: pasteboard)
                finish(tr("Copied", "Скопировано"))
            case .save:
                let format = Preferences.format
                let suggestion = Files.suggestedURL(folder: Preferences.folder, base: filename, fileExtension: format.rawValue)
                // The capture windows sit above system panels on every display.
                hide()
                choosingDestination = true
                let destination = chooseDestination(suggestion, format.type)
                choosingDestination = false
                guard let url = destination, !finished else {
                    show()
                    return
                }
                try Files.save(view.result(), to: url, format: format)
                saved(url)
            }
        } catch { failure(error) }
    }

    private func failure(_ error: Error) {
        hide()
        let alert = NSAlert(error: error)
        alert.runModal()
        show()
    }

    private func saved(_ url: URL) {
        RecentItem.add(url)
        finish(tr("Saved to ", "Сохранено в ") + url.deletingLastPathComponent().lastPathComponent)
    }
}
