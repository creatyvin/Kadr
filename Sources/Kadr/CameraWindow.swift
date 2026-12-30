import AppKit
import AVFoundation
import SwiftUI

private final class PreviewWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class BubbleHost: NSHostingView<BubbleView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class BubblePanel: NSPanel {
    private(set) var display: NSScreen
    var moved: ((CGRect, NSScreen) -> Void)?
    private var dragAnchor: CGPoint?
    private var compact = false
    var circle: CGRect { CameraDesign.circle.offsetBy(dx: frame.minX, dy: frame.minY) }

    init(screen: NSScreen) {
        display = screen
        let rect = CameraDesign.lowerRight(in: screen.visibleFrame)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }

    func reposition(on screen: NSScreen) {
        display = screen
        setFrameOrigin(frame.moved(dx: 0, dy: 0, in: screen.visibleFrame).origin)
        moved?(circle, screen)
    }

    func setCompact(_ value: Bool) {
        guard compact != value else { return }
        compact = value
        let size = value ? CameraDesign.compactBubble : CameraDesign.bubble
        let box = CGRect(origin: frame.origin, size: size).moved(dx: 0, dy: 0, in: display.visibleFrame)
        setFrame(box, display: true)
        moved?(circle, display)
    }

    func move(to screen: NSScreen) {
        guard screen.captureID != display.captureID else { return }
        display = screen
        setFrameOrigin(CameraDesign.lowerRight(in: screen.visibleFrame).origin)
        moved?(circle, screen)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where CameraDesign.canDrag(at: event.locationInWindow, compact: compact):
            dragAnchor = event.locationInWindow
            return
        case .leftMouseDragged where dragAnchor != nil:
            guard let anchor = dragAnchor else { return }
            guard let next = Screen.underPointer else { return }
            display = next
            let p = NSEvent.mouseLocation
            let desired = CGRect(origin: CGPoint(x: p.x - anchor.x, y: p.y - anchor.y), size: frame.size)
            setFrameOrigin(desired.moved(dx: 0, dy: 0, in: display.visibleFrame).origin)
            moved?(circle, display)
            return
        case .leftMouseUp where dragAnchor != nil:
            dragAnchor = nil
            return
        default: super.sendEvent(event)
        }
    }
}

@MainActor
final class CameraWindow: NSObject, NSWindowDelegate {
    private let model: CameraModel
    private let movie = MovieSession()
    private let window: NSWindow
    private var bubble: BubblePanel?
    private var photo: CGImage?
    private var closing = false
    private var confirmingClose = false
    private var quitAfterSaving = false
    private var takingScreenshot = false
    private var restoreFocus = false
    private var target: NSScreen?
    var onClose: ((CGImage?) -> Void)?
    private(set) var photoName: String?
    var captureSource: (() -> CaptureSource?)? {
        didSet { movie.captureSource = captureSource }
    }
    var onSettings: (() -> Void)?
    var onMovieSaved: ((URL, Bool?) -> Void)?
    var busy: Bool { movie.busy }
    var frame: CGRect { window.frame }
    var bubbleFrame: CGRect? { bubble?.frame }
    var floating: Bool { window.level >= .floating && !window.hidesOnDeactivate }
    var activeScreen: NSScreen? { bubble?.display ?? window.screen ?? target }

    init(model: CameraModel) {
        self.model = model
        window = PreviewWindow(contentRect: CGRect(origin: .zero, size: CameraDesign.size),
                               styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        movie.uploads = .shared
        window.delegate = self
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        window.title = tr("Kadr camera", "Камера Kadr")
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.hasShadow = true
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.animationBehavior = .none
        let view = CameraView(model: model, movie: movie, onRecord: { [weak self] in self?.begin() },
                              onChooseCamera: { [weak self] in self?.cameraMenu() },
                              onChooseMicrophone: { [weak self] in self?.microphoneMenu() },
                              onSettings: { [weak self] in self?.openSettings() },
                              onDiscard: { [weak self] in self?.close(deleting: true) })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: CameraDesign.size)
        window.contentView = host
        model.onCancel = { [weak self] in self?.close() }
        model.onPhoto = { [weak self] photo in
            guard let self else { return }
            self.photoName = Files.name(source: self.captureSource?())
            self.photo = photo
            self.finishClose()
        }
        model.onFrame = { [weak movie] frame in movie?.updateCamera(frame) }
        model.onInterruption = { [weak self] reason in
            guard let self else { return }
            if self.movie.phase.live, self.model.mode == .screen {
                // Losing the camera must not terminate an otherwise valid display recording.
                self.model.disableCamera()
                self.bubble?.setCompact(true)
            } else {
                self.movie.interrupt(reason, camera: self.model)
            }
        }
        movie.onStop = { [weak self] in
            guard let self else { return }
            self.movie.stop(camera: self.model)
        }
        movie.onChange = { [weak self] phase in self?.changed(phase) }
        movie.onError = { [weak self] _ in
            guard let self, !self.closing, !self.takingScreenshot else { return }
            if !self.window.isVisible && !self.busy { self.show(mode: .screen) }
        }
        movie.onSaved = { [weak self] url in
            guard let self else { return }
            self.onMovieSaved?(url, self.movie.fileCopied)
            self.finishClose()
            if self.quitAfterSaving {
                // Allow the save callback to finish scheduling a pending upload.
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(interrupted), name: name, object: nil)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(hidden), name: NSApplication.didHideNotification, object: nil)
        center.addObserver(self, selector: #selector(displayChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(self, selector: #selector(devicesChanged), name: name, object: nil)
        }
    }

    func beginScreenshot() {
        movie.markup.endDrawing()
        model.manualShutter()
        restoreFocus = window.isKeyWindow
        takingScreenshot = true
    }

    func endScreenshot() {
        takingScreenshot = false
        if movie.phase == .ready || (movie.issue != nil && !busy && !window.isVisible) {
            show(mode: model.mode)
        } else if restoreFocus && window.isVisible {
            window.makeKeyAndOrderFront(nil)
        }
    }

    func showIssue(_ issue: CaptureIssue) {
        movie.issue = issue
        if !busy { show(mode: model.mode) }
    }

    private func cameraMenu() {
        guard !busy else { return }
        model.manualShutter()
        cameraChoices().popUp(positioning: nil, at: CGPoint(x: 44, y: window.frame.height - 42), in: window.contentView)
    }

    private func cameraChoices() -> NSMenu {
        model.refreshDevices()
        let menu = NSMenu()
        if model.devices.isEmpty {
            menu.addItem(withTitle: tr("No cameras available", "Нет доступных камер"), action: nil, keyEquivalent: "")
        }
        for device in model.devices {
            let item = menu.addItem(withTitle: device.name, action: #selector(chooseDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.id
            item.state = model.selectedID == device.id ? .on : .off
        }
        return menu
    }

    @objc private func chooseDevice(_ sender: NSMenuItem) {
        guard !closing, !busy || movie.phase.live, let id = sender.representedObject as? String else { return }
        model.chooseDevice(id)
        bubble?.setCompact(model.phase == .off)
    }

    private func microphoneMenu() {
        guard !busy, !movie.requestingMic else { return }
        model.manualShutter()
        let menu = microphoneChoices()
        menu.popUp(positioning: nil, at: CGPoint(x: window.frame.width - max(160, menu.size.width) - 12,
                                                y: window.frame.height - 42), in: window.contentView)
    }

    private func microphoneChoices() -> NSMenu {
        movie.refreshMicrophones()
        let menu = NSMenu()
        let mute = menu.addItem(withTitle: tr("Microphone off", "Микрофон выкл."),
                                action: #selector(chooseInput(_:)), keyEquivalent: "")
        mute.target = self
        mute.state = movie.microphone ? .off : .on
        menu.addItem(.separator())
        if movie.microphones.isEmpty {
            menu.addItem(withTitle: tr("No microphones found", "Нет доступных микрофонов"), action: nil, keyEquivalent: "")
        }
        for mic in movie.microphones {
            let item = menu.addItem(withTitle: mic.name, action: #selector(chooseInput(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mic.id
            item.state = movie.microphone && movie.microphoneID == mic.id ? .on : .off
        }
        return menu
    }

    @objc private func chooseInput(_ sender: NSMenuItem) {
        let id = sender.representedObject as? String
        Task { [weak self] in await self?.movie.chooseMicrophone(id) }
    }

    func toggleBubbleCamera() {
        guard let bubble, !closing, !busy || movie.phase.live else { return }
        if model.phase == .off {
            model.open()
            if model.phase == .permission {
                Task { [weak self] in await self?.model.authorize() }
            } else if model.phase == .denied {
                KadrAccess.camera.open()
            }
        } else {
            model.disableCamera()
        }
        bubble.setCompact(model.phase == .off)
    }

    func bubbleSettings() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func group(_ title: String, _ symbol: String, _ choices: NSMenu, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.submenu = choices
            item.isEnabled = enabled
        }
        group(tr("Camera", "Камера"), "video", cameraChoices())
        group(tr("Microphone", "Микрофон"), "mic", microphoneChoices(), enabled: !busy && !movie.requestingMic)
        let displays = NSMenu()
        for screen in NSScreen.screens {
            guard let id = screen.captureID else { continue }
            let item = displays.addItem(withTitle: screen.localizedName, action: #selector(chooseDisplay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: id)
            item.state = activeScreen?.captureID == id ? .on : .off
        }
        group(tr("Display", "Монитор"), "display", displays)
        menu.addItem(.separator())
        let cursor = menu.addItem(withTitle: tr("Show cursor in recording", "Показывать курсор в записи"),
                                  action: #selector(toggleCursor), keyEquivalent: "")
        cursor.target = self
        cursor.state = movie.showsCursor ? .on : .off
        cursor.isEnabled = !busy
        let clicks = menu.addItem(withTitle: tr("Highlight clicks", "Подсвечивать клики"),
                                  action: #selector(toggleClicks), keyEquivalent: "")
        clicks.target = self
        clicks.state = movie.markup.showsClicks ? .on : .off
        menu.addItem(.separator())
        let preferences = menu.addItem(withTitle: tr("Kadr Settings…", "Настройки Kadr…"),
                                        action: #selector(openSettings), keyEquivalent: ",")
        preferences.target = self
        preferences.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        return menu
    }

    @objc private func openSettings() { onSettings?() }

    func prepareForSettings() {
        movie.markup.endDrawing()
        window.level = .normal
        model.manualShutter()
        movie.reviewPlayer?.pause()
    }

    func finishSettings() { window.level = .floating }

    private func showBubbleSettings() {
        guard let bubble, !busy || movie.phase.live else { return }
        let menu = bubbleSettings()
        menu.popUp(positioning: nil, at: CGPoint(x: bubble.frame.width - 34, y: bubble.frame.height - 38),
                   in: bubble.contentView)
    }

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        guard !closing, !busy || movie.phase.live, let id = sender.representedObject as? NSNumber,
              let screen = NSScreen.screens.first(where: { $0.captureID == id.uint32Value }) else { return }
        bubble?.move(to: screen)
    }

    @objc private func toggleClicks() { movie.markup.showsClicks.toggle() }

    @objc private func toggleCursor() {
        movie.showsCursor.toggle()
    }

    @objc nonisolated private func devicesChanged() {
        Task { @MainActor [weak self] in
            guard let self, !self.closing else { return }
            self.model.refreshDevices()
            self.movie.refreshMicrophones()
            if self.movie.microphone && self.movie.input == nil {
                self.movie.interrupt(CaptureIssue.missingInput.message, camera: self.model)
            }
        }
    }

    func position(on screen: NSScreen) {
        target = screen
        window.setFrame(CameraDesign.centered(in: screen.frame, visible: screen.visibleFrame), display: false)
    }

    private func makeBubble(on screen: NSScreen) -> BubblePanel {
        let panel = BubblePanel(screen: screen)
        let view = BubbleView(camera: model, movie: movie, cancel: { [weak self] in self?.close() },
                              record: { [weak self] in self?.begin() },
                              expand: { [weak self] in self?.show(mode: .screen) },
                              toggleCamera: { [weak self] in self?.toggleBubbleCamera() },
                              settings: { [weak self] in self?.showBubbleSettings() })
        let host = BubbleHost(rootView: view)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: CameraDesign.bubble)
        panel.contentView = host
        panel.moved = { [weak self] frame, screen in
            self?.target = screen
            self?.movie.moveCircle(frame, on: screen)
            if let self, self.movie.phase.live { self.movie.markup.move(to: screen) }
        }
        panel.setCompact(model.phase == .off)
        return panel
    }

    private var pointerScreen: NSScreen? {
        Screen.underPointer ?? NSScreen.main
    }

    func showQuick() {
        guard !closing, let screen = pointerScreen else { return }
        if movie.phase == .recording, bubble != nil, !takingScreenshot {
            movie.markup.toggleDrawing()
            return
        }
        guard !busy else { show(); return }
        model.chooseMode(.screen)
        window.orderOut(nil)
        bubble?.orderOut(nil)
        target = screen
        bubble = makeBubble(on: screen)
        bubble?.orderFrontRegardless()
        if model.phase != .off { model.open() }
    }

    func show(mode: CameraMode? = nil) {
        guard !closing else { return }
        if let bubble, busy, movie.phase.live || bubble.isVisible {
            bubble.orderFrontRegardless()
            return
        }
        if !busy {
            if let bubble {
                bubble.orderOut(nil)
                self.bubble = nil
                model.chooseMode(mode ?? .photo)
            } else if let mode { model.chooseMode(mode) }
            if let screen = pointerScreen { position(on: screen) }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if !busy && model.phase != .off { model.open() }
    }

    private func begin() {
        guard let screen = activeScreen, !busy, !takingScreenshot, model.canRecord else { return }
        target = screen
        if model.mode == .screen && bubble == nil { bubble = makeBubble(on: screen) }
        movie.begin(camera: model, screen: screen, circle: bubble?.circle ?? .zero)
    }

    private func changed(_ phase: MovieSession.Phase) {
        guard !closing else { return }
        if !phase.live { movie.markup.stop() }
        if phase.live, let bubble {
            movie.markup.move(to: bubble.display)
            movie.markup.recording = phase == .recording
            window.orderOut(nil)
            movie.moveCircle(bubble.circle, on: bubble.display)
            bubble.orderFrontRegardless()
        } else if phase == .idle || phase == .stopping {
            bubble?.orderOut(nil)
            bubble = nil
        } else if phase == .ready {
            quitAfterSaving = false
            if let screen = NSScreen.screens.first(where: { $0 === target }) ?? NSScreen.main { position(on: screen) }
            guard !takingScreenshot else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func hidden() {
        if busy { interrupted() } else { finishClose() }
    }

    @objc private func interrupted() {
        if movie.phase.live {
            movie.interrupt(tr("Recording stopped when the session was interrupted.",
                               "Запись остановлена при прерывании сеанса."), camera: model)
        } else if movie.phase == .idle || movie.phase == .preparing { finishClose() }
    }

    @objc private func displayChanged() {
        if model.mode == .screen && busy {
            guard let id = activeScreen?.captureID, let screen = NSScreen.screens.first(where: { $0.captureID == id }) else {
                movie.interrupt(tr("Recording display disconnected.", "Записываемый монитор отключён."), camera: model)
                return
            }
            bubble?.reposition(on: screen)
        } else if let bubble {
            if let screen = NSScreen.screens.first(where: { $0.captureID == bubble.display.captureID }) {
                bubble.reposition(on: screen)
            } else { showQuick() }
        } else if let screen = window.screen ?? NSScreen.main { position(on: screen) }
    }

    private func closeChoice(deleting: Bool) -> MovieSession.CloseChoice {
        NSApp.activate()
        let alert = NSAlert()
        if deleting {
            alert.messageText = tr("Delete this recording?", "Удалить эту запись?")
            alert.informativeText = tr("This video has not been saved.", "Видео ещё не сохранено.")
            alert.addButton(withTitle: tr("Cancel", "Отмена"))
            alert.addButton(withTitle: tr("Delete", "Удалить")).hasDestructiveAction = true
            return alert.runModal() == .alertSecondButtonReturn ? .discard : .cancel
        }
        alert.messageText = movie.phase.live
            ? tr("Stop and save this recording?", "Остановить и сохранить запись?")
            : tr("Save this recording?", "Сохранить запись?")
        alert.informativeText = tr("Choose a name and folder for the MP4 in the next window.",
                                   "В следующем окне можно выбрать имя и папку для файла MP4.")
        alert.addButton(withTitle: tr("Save…", "Сохранить…"))
        alert.addButton(withTitle: tr("Cancel", "Отмена")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: tr("Delete", "Удалить")).hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    func close(deleting: Bool = false, quitting: Bool = false) {
        guard !closing, !confirmingClose, movie.phase != .stopping else { return }
        confirmingClose = true
        defer { confirmingClose = false }
        let closeNow = movie.requestClose(camera: model) { closeChoice(deleting: deleting) }
        if closeNow { finishClose() }
        else if quitting && movie.phase == .stopping { quitAfterSaving = true }
    }

    private func finishClose() {
        guard !closing else { return }
        closing = true
        window.close()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if model.phase == .denied { model.open() }
    }

    func windowWillClose(_ notification: Notification) {
        closing = true
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        bubble?.orderOut(nil)
        bubble = nil
        movie.markup.stop()
        movie.cancel()
        model.stop()
        let callback = onClose
        onClose = nil
        callback?(photo)
        photo = nil
    }
}
