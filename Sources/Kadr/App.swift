import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private let hotkey = HotKey()
    private var localScreenshotKey: Any?
    private let cameraKey = HotKey(.camera)
    private let quickKey = HotKey(.quickMovie)
    private let editors = EditorStack()
    private var session: Session? { editors.current }
    private var camera: CameraWindow?
    private var preparing = false
    private var restarting = false
    private var panel: NSWindow?
    private var sessionSettings: NSWindow? { editors.settings }
    private var toast: NSPanel?
    private var previous: NSRunningApplication?
    private var screenshotSource: CaptureSource?

    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--check-access") {
            func status(_ type: AVMediaType) -> String {
                switch AVCaptureDevice.authorizationStatus(for: type) {
                case .authorized: return "authorized"
                case .denied: return "denied"
                case .notDetermined: return "not requested"
                default: return "restricted"
                }
            }
            print("Screen preflight:", CGPreflightScreenCaptureAccess())
            print("Camera:", status(.video))
            print("Microphone:", status(.audio))
            print("Displays:", NSScreen.screens.count)
            print("Google sign-in:", GoogleClient.bundled == nil ? "manual" : "bundled")
            print("Launch at login:", SMAppService.mainApp.status == .enabled)
            return
        }
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private var label: String { hotkey.current?.title ?? tr("Menu only", "Через меню") }
    private var cameraLabel: String { cameraKey.current?.title ?? tr("Menu only", "Через меню") }
    private var quickLabel: String { quickKey.current?.title ?? tr("Menu only", "Через меню") }
    private var quickFallback: Bool { quickKey.current != Shortcut.quickPreferred }
    private var cameraFallback: Bool { cameraKey.current != Shortcut.cameraPreferred }
    private var fallback: Bool { hotkey.current != Shortcut.preferred }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "viewfinder.circle", accessibilityDescription: "Kadr")
        status.menu = NSMenu()
        status.menu?.delegate = self
        UploadCenter.shared.notify = { [weak self] in self?.showToast($0) }
        UploadCenter.shared.openSettings = { [weak self] in self?.youtubeSettings() }
        UploadCenter.shared.start()
        ReleaseUpdates.shared.mayRestart = { [weak self] in
            guard let self, !self.preparing, !self.restarting, self.session == nil, self.camera == nil,
                  self.panel?.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
            let uploads = UploadCenter.shared
            return uploads.active == nil && !uploads.showingConnection && !uploads.connecting && !uploads.confirming
        }
        ReleaseUpdates.shared.start()
        hotkey.pressed = { [weak self] in
            if !SettingsView.recordingShortcut { self?.capture() }
        }
        // A key delivered directly to a Kadr window or sheet may not go through Carbon.
        // Only handle the active screenshot combination, leaving shortcut editing alone.
        localScreenshotKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !SettingsView.recordingShortcut else { return event }
            if let settings = (event.window ?? NSApp.keyWindow) as? SettingsWindow,
               settings.handleMinimize(event) { return nil }
            guard let key = hotkey.current, key.matches(event) else { return event }
            if !event.isARepeat { capture() }
            return nil
        }
        cameraKey.pressed = { [weak self] in
            guard let self, sessionSettings == nil, NSApp.modalWindow == nil, !preparing, session?.isPhoto != false else { return }
            if let camera { camera.show(); return }
            if session?.isPhoto == true { session?.retake() }
            else if session == nil { openCamera() }
        }
        quickKey.pressed = { [weak self] in self?.openQuickMovie() }
        quickKey.activatePreferred()
        cameraKey.activatePreferred()
        hotkey.activatePreferred()
        updateTip()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resume),
                                                           name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(recheck),
                                                           name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        if CommandLine.arguments.contains("--settings") {
            settings()
        } else if !Preferences.store.bool(forKey: "welcomed") {
            welcome()
        } else if NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem {
            settings()
        } else if fallback {
            showToast("Kadr  ·  " + label)
        }
    }

    @objc private func resume() {
        guard !restarting else { return }
        editors.finishAll()
        quickKey.reconnect()
        hotkey.reconnect()
        cameraKey.reconnect()
        updateTip()
    }
    @objc private func recheck() {
        guard !restarting else { return }
        if (fallback || cameraFallback || quickFallback) && session == nil && camera == nil {
            quickKey.activatePreferred()
            hotkey.activatePreferred()
            cameraKey.activatePreferred()
            updateTip()
        }
    }
    private func updateTip() {
        status.button?.toolTip = tr("Screen ", "Экран ") + label + tr("  ·  Camera ", "  ·  Камера ") + cameraLabel
            + tr("  ·  Screen + camera ", "  ·  Экран + камера ") + quickLabel
        Preferences.store.set(quickLabel, forKey: "activeQuickMovieShortcut")
        Preferences.store.set(cameraLabel, forKey: "activeCameraShortcut")
        Preferences.store.set(label, forKey: "activeShortcut")
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let visible = sessionSettings ?? panel, visible.attachedSheet != nil {
            NSApp.activate()
            visible.makeKeyAndOrderFront(nil)
        } else if !preparing { settings() }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return item
        }
        _ = add(tr("Take screenshot", "Сделать снимок") + "    " + label, "viewfinder", #selector(now))
        _ = add(tr("Camera…", "Камера…") + "    " + cameraLabel, "camera", #selector(openCamera))
        _ = add(tr("Camera video…", "Видео с камеры…"), "video", #selector(openVideo))
        _ = add(tr("Screen + camera…", "Экран + камера…") + "    " + quickLabel, "person.crop.circle", #selector(openQuickMovie))
        _ = add(tr("Capture in 3 seconds", "Снимок через 3 секунды"), "timer", #selector(delayed))
        menu.addItem(.separator())
        _ = add(tr("Gallery…", "Галерея…"), "rectangle.grid.2x2", #selector(gallery))
        let uploads = UploadCenter.shared
        let pending = uploads.visibleJobs.filter { $0.state != .finished }.count
        let title = tr("YouTube & Zoom", "YouTube и Zoom") + (pending == 0 ? "" : " · \(pending)")
        _ = add(title + "…", "arrow.up.circle", #selector(youtubeSettings))
        if let link = uploads.visibleJobs.filter({ $0.link != nil }).max(by: { $0.updated < $1.updated })?.link {
            let copy = add(tr("Copy latest YouTube link", "Скопировать последнюю ссылку YouTube"),
                           "link", #selector(openItem(_:)))
            copy.representedObject = link
        }
        let gallery = add(tr("Recent screenshots", "Недавние снимки"), "photo.stack", #selector(openFolder))
        let submenu = NSMenu()
        let folder = submenu.addItem(withTitle: tr("Open save folder", "Открыть папку снимков"),
                                     action: #selector(openFolder), keyEquivalent: "")
        folder.target = self
        let items = RecentItem.items
        if !items.isEmpty {
            submenu.addItem(.separator())
            for recent in items {
                let url = recent.url
                let time = recent.created.formatted(date: .omitted, time: .shortened)
                let name = url.isFileURL ? url.lastPathComponent : tr("Copy link", "Скопировать ссылку") + " · " + time
                let entry = submenu.addItem(withTitle: name, action: #selector(openItem(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = url
                entry.image = NSImage(systemSymbolName: url.isFileURL ? "photo" : "link", accessibilityDescription: nil)
            }
            submenu.addItem(.separator())
            submenu.addItem(withTitle: tr("Clear list", "Очистить список"), action: #selector(clear),
                            keyEquivalent: "").target = self
        }
        gallery.submenu = submenu
        _ = add(tr("Practice on a sample", "Демо на примере"), "mountain.2", #selector(demo))
        menu.addItem(.separator())
        _ = add(tr("Settings…", "Настройки…"), "gearshape", #selector(settings), key: ",")
        _ = add(tr("Quit Kadr", "Завершить Kadr"), "power", #selector(quit), key: "q")
    }

    @objc private func gallery() {
        let view = Gallery(openFolder: { [weak self] in self?.openFolder() },
                           capture: { [weak self] in self?.now() },
                           camera: { [weak self] in self?.openCamera() },
                           settings: { [weak self] in self?.settings() })
        present(view, title: tr("Kadr Gallery", "Галерея Kadr"))
    }

    @objc private func openFolder() { NSWorkspace.shared.open(Preferences.folder) }
    @objc private func clear() { RecentItem.items = [] }
    @objc private func openItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if url.isFileURL {
            if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
            else { showToast(tr("File no longer available", "Файл не найден")) }
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            showToast(tr("Link copied", "Ссылка скопирована"))
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        ReleaseUpdates.shared.onQuit()
        if let localScreenshotKey { NSEvent.removeMonitor(localScreenshotKey) }
        UploadCenter.shared.stop()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if restarting { return .terminateCancel }
        if let camera, camera.busy {
            camera.close(quitting: true)
            if self.camera != nil { return .terminateCancel }
        }
        return .terminateNow
    }

    private func present<V: View>(_ view: V, title: String) {
        guard session == nil, !preparing else { return }
        if let camera { camera.show(); return }
        panel?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.center()
        panel = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func welcome() {
        let view = Welcome(shortcut: label, fallback: fallback, start: { [weak self] in self?.now() },
                           demo: { [weak self] in self?.demo() }, camera: { [weak self] in self?.openCamera() },
                           settings: { [weak self] in self?.settings() })
        present(view, title: "Kadr")
        Preferences.store.set(true, forKey: "welcomed")
    }

    @objc private func settings() { showSettings(youtube: false) }
    @objc private func youtubeSettings() { showSettings(youtube: true) }

    private func showSettings(youtube: Bool) {
        guard !preparing, NSApp.modalWindow == nil else { return }
        let contextual = session != nil || camera != nil
        let youtube = youtube || UploadCenter.shared.showingConnection
        if let window = (contextual ? sessionSettings : panel) as? SettingsWindow,
           window.isVisible || window.isMiniaturized || window.collapsed || window === sessionSettings {
            window.reveal(youtube: youtube)
            return
        }
        let permissions = PermissionModel()
        let view = SettingsView(register: { [weak self] candidate, mode in
            guard let self else { return false }
            switch mode {
            case .quickMovie:
                guard hotkey.current != candidate, cameraKey.current != candidate, quickKey.register(candidate) else { return false }
                Shortcut.quickPreferred = candidate
            case .camera:
                guard quickKey.current != candidate, hotkey.current != candidate, cameraKey.register(candidate) else { return false }
                Shortcut.cameraPreferred = candidate
            case .screen:
                guard quickKey.current != candidate, cameraKey.current != candidate, hotkey.register(candidate) else { return false }
                Shortcut.preferred = candidate
            }
            updateTip()
            return true
        }, start: { [weak self] in self?.now() }, demo: { [weak self] in self?.demo() },
           camera: { [weak self] in self?.openCamera() }, shortcut: label, fallback: fallback,
           cameraShortcut: cameraLabel, cameraFallback: cameraFallback,
           quickShortcut: quickLabel, quickFallback: quickFallback, permissions: permissions,
           reset: { [weak self] access in
               guard PermissionReset.confirm(access) else { return }
               self?.restart(permissions, action: .reset(access))
           }, restart: { [weak self] in self?.restart(permissions) }, youtube: youtube,
           inSession: contextual, back: { [weak self] in self?.sessionSettings?.performClose(nil) })
        let title = tr("Kadr Settings", "Настройки Kadr")
        let window = SettingsWindow(contentViewController: NSHostingController(rootView: view))
        window.configure()
        window.title = title
        window.center()
        if contextual {
            // Keep the editor, recording and unsaved review alive behind Settings.
            camera?.prepareForSettings()
            window.delegate = self
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            NSApp.activate()
            editors.showSettings(window)
        } else {
            panel?.close()
            panel = window
            window.reveal()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            editors.closing(window)
            if !editors.hasSettings { camera?.finishSettings() }
        }
    }

    private enum RestartAction {
        case restart
        case reset(KadrAccess?)
    }

    private func restart(_ permissions: PermissionModel, action: RestartAction = .restart) {
        guard !restarting, !preparing, !permissions.pending, session == nil, camera == nil,
              NSApp.modalWindow == nil else { return }
        restarting = true
        preparing = true
        panel?.ignoresMouseEvents = true
        let bundleID = Bundle.main.bundleIdentifier
        Task { [self] in
            do {
                if case .reset(let access) = action {
                    try await Task.detached {
                        try PermissionReset.perform(access, bundleID: bundleID)
                    }.value
                }
                // Free all three global combinations before registering them in the new instance.
                for key in [hotkey, cameraKey, quickKey] { key.unregister() }
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.arguments = ["--settings"]
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
                restarting = false
                NSApp.terminate(nil)
            } catch {
                restarting = false
                preparing = false
                panel?.ignoresMouseEvents = false
                permissions.refresh()
                resume()
                NSAlert(error: error).runModal()
            }
        }
    }

    @objc private func now() { capture() }
    @objc private func delayed() { capture(delay: 3) }
    @objc private func demo() { capture(sample: true) }

    private func capture(delay: Int = 0, sample: Bool = false) {
        guard !preparing, !restarting else { return }
        preparing = true
        let parent = session
        let pointedScreen = Screen.underPointer
        let front = NSWorkspace.shared.frontmostApplication
        if camera == nil && parent == nil { previous = front }
        Task { [self] in
            defer { preparing = false }
            // Let the triggering menu close. Leave all visible panels and sheets in the frame.
            try? await Task.sleep(for: .milliseconds(130 + delay * 1000))
            guard session === parent else { return }
            do {
                guard let screen = delay == 0 ? pointedScreen : Screen.underPointer else {
                    throw Failure(tr("Display unavailable.", "Монитор недоступен."))
                }
                let capturedAt = Date()
                let source = sample ? nil : CaptureSource.current(fallback: previous, screen: screen)
                let snapshot: Snapshot
                if sample {
                    let size = screen.frame.size, scale = screen.backingScaleFactor
                    let image = Sample.image(width: Int(size.width * scale), height: Int(size.height * scale))
                    snapshot = Snapshot(image: image, size: size)
                } else {
                    snapshot = try await Screen.snapshot(on: screen)
                }
                guard session === parent,
                      NSScreen.screens.contains(where: { $0.captureID == screen.captureID }) else { return }
                let editor = Session(images: [(screen, snapshot)])
                editor.filename = Files.name(capturedAt, source: source)
                if parent == nil, let camera {
                    screenshotSource = source
                    camera.beginScreenshot()
                }
                edit(editor, returnTo: front)
            } catch {
                let issue = CaptureIssue.screenError(error)
                if let camera { camera.showIssue(issue) }
                else if issue.settings == .screen { permissionHelp() }
                else { NSAlert(error: error).runModal() }
            }
        }
    }

    @objc private func openCamera() { launchCamera(.photo) }
    @objc private func openVideo() { launchCamera(.video) }
    @objc private func openQuickMovie() { launchCamera(.screen, quick: true) }

    private func launchCamera(_ mode: CameraMode, quick: Bool = false) {
        guard !preparing, sessionSettings == nil, session?.isPhoto != false, NSApp.modalWindow == nil else { return }
        if let camera {
            if quick { camera.showQuick() } else { camera.show(mode: mode) }
            return
        }
        if let session {
            // A retake replaces the photo. Never keep a hidden editor blocking the screen shortcut.
            session.onFinish = nil
            session.finish()
            editors.remove(session)
        } else { previous = NSWorkspace.shared.frontmostApplication }
        let screen = Screen.underPointer ?? NSScreen.main
        toast?.orderOut(nil)
        if panel?.isVisible != true { panel = nil }
        panel?.orderOut(nil)
        let camera = CameraWindow(model: CameraModel(mode: mode))
        camera.onSettings = { [weak self] in self?.settings() }
        camera.captureSource = { [weak self, weak camera] in
            self?.screenshotSource ?? CaptureSource.current(fallback: self?.previous, screen: camera?.activeScreen)
        }
        camera.onMovieSaved = { [weak self] url, copied in
            if let copied {
                self?.showToast(copied ? tr("Video saved and copied  ·  ⌘V", "Видео сохранено и скопировано  ·  ⌘V")
                                       : tr("Saved, but couldn't copy the video", "Видео сохранено, но скопировать не удалось"))
            } else { self?.showToast(tr("Saved ", "Сохранено ") + url.lastPathComponent) }
        }
        self.camera = camera
        camera.onClose = { [weak self, weak camera] photo in
            guard let self else { return }
            let photoName = camera?.photoName
            let photoScreen = camera?.activeScreen ?? screen
            self.camera = nil
            guard let photo, let display = NSScreen.screens.first(where: { $0 === photoScreen }) ?? NSScreen.main else {
                if session != nil { return }
                if let panel, !NSApp.isHidden { panel.makeKeyAndOrderFront(nil) }
                else { restorePrevious() }
                return
            }
            panel?.close()
            panel = nil
            let editor = Session(photo: photo, screen: display)
            if let photoName { editor.filename = photoName }
            edit(editor)
        }
        if quick { camera.showQuick() } else { camera.show() }
    }

    private func restorePrevious() {
        if NSApp.isActive, let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate()
        }
        previous = nil
    }

    private func edit(_ editor: Session, returnTo front: NSRunningApplication? = nil) {
        editor.onCamera = { [weak self] in self?.openCamera() }
        editor.onSettings = { [weak self] in self?.settings() }
        editor.onFinish = { [weak self, weak editor] message in
            guard let self, let editor, editors.remove(editor) else { return }
            defer { if let message { showToast(message) } }
            guard session == nil else { return }
            screenshotSource = nil
            if let camera {
                camera.endScreenshot()
                if let sessionSettings {
                    guard (sessionSettings as? SettingsWindow)?.collapsed != true else { return }
                    (sessionSettings.attachedSheet ?? sessionSettings).makeKeyAndOrderFront(nil)
                    return
                }
                if NSApp.isActive, let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    front.activate()
                }
            } else {
                if let panel, panel.isVisible, front?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                    (NSApp.modalWindow ?? panel.attachedSheet ?? panel).makeKeyAndOrderFront(nil)
                }
                restorePrevious()
            }
        }
        editors.push(editor)
    }

    private func permissionHelp() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = tr("Allow screen recording for Kadr", "Разрешите запись экрана для Kadr")
        alert.informativeText = tr(
            "In System Settings → Privacy & Security → Screen & System Audio Recording, enable Kadr. Reopen the app if macOS asks, then press \(label).",
            "В системных настройках откройте «Конфиденциальность и безопасность» → «Запись экрана и системного звука» и включите Kadr. Если macOS попросит, перезапустите приложение. Затем нажмите \(label).")
        alert.addButton(withTitle: tr("Open Settings", "Открыть настройки"))
        alert.addButton(withTitle: tr("Kadr permissions", "Разрешения Kadr"))
        alert.addButton(withTitle: tr("Later", "Позже"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: KadrAccess.screen.open()
        case .alertSecondButtonReturn: DispatchQueue.main.async { [weak self] in self?.settings() }
        default: break
        }
    }

    private func showToast(_ string: String) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
        toast?.orderOut(nil)
        let label = NSTextField(labelWithString: string)
        label.textColor = .white
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        let size = label.frame.size
        let box = NSPanel(contentRect: NSRect(x: screen.frame.midX - size.width/2 - 16, y: screen.visibleFrame.minY + 38,
                                              width: size.width + 32, height: size.height + 20),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        box.isOpaque = false
        box.backgroundColor = .clear
        box.ignoresMouseEvents = true
        box.level = .floating
        box.hidesOnDeactivate = false
        box.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        box.contentView?.wantsLayer = true
        box.contentView?.layer?.cornerRadius = 11
        box.contentView?.layer?.backgroundColor = ToolButton.base.cgColor
        label.setFrameOrigin(NSPoint(x: 16, y: 10))
        box.contentView?.addSubview(label)
        toast = box
        box.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak box] in box?.orderOut(nil) }
    }
}
