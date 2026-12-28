import AppKit
import SwiftUI
import ServiceManagement

// Use the property wrapper directly on command-line toolchains without SwiftUIMacros.
typealias LocalState<Value> = SwiftUI.State<Value>

private struct WelcomeArt: View {
    private static let landscape = Sample.image(width: 940, height: 318)
    var body: some View {
        ZStack {
            Image(decorative: Self.landscape, scale: 2).resizable()
            Rectangle().fill(.black.opacity(0.30)).mask {
                Rectangle().overlay {
                    Rectangle().frame(width: 228, height: 89).offset(y: -15).blendMode(.destinationOut)
                }.compositingGroup()
            }
            Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(width: 228, height: 89)
                .overlay {
                    ForEach([-1, 1], id: \.self) { x in
                        ForEach([-1, 1], id: \.self) { y in
                            RoundedRectangle(cornerRadius: 1).fill(.white).frame(width: 5, height: 5)
                                .offset(x: CGFloat(x) * 114, y: CGFloat(y) * 52.5)
                        }
                    }
                }
                .offset(y: -15)
            Image(systemName: "arrow.up.right").font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white).offset(x: 20, y: -11).shadow(radius: 3)
            HStack(spacing: 9) {
                Image(systemName: "arrow.up.right").foregroundStyle(Color.mint)
                Image(systemName: "rectangle")
                Image(systemName: "pencil")
                RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: Ink.red.color)).frame(width: 11, height: 11)
                Divider().frame(height: 13)
                Image(systemName: "arrow.uturn.backward")
                Image(systemName: "arrow.uturn.forward").opacity(0.4)
                Divider().frame(height: 13)
                Image(systemName: "gearshape")
                Image(systemName: "square.and.arrow.down")
                Image(systemName: "doc.on.doc").foregroundStyle(Color.mint)
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .padding(8).background(Color(red: 0.08, green: 0.09, blue: 0.13), in: RoundedRectangle(cornerRadius: 8))
            .offset(y: 53)
        }
        .frame(height: 154).clipShape(RoundedRectangle(cornerRadius: 13))
        .accessibilityHidden(true)
    }
}

struct Welcome: View {
    let shortcut: String
    let fallback: Bool
    let start: () -> Void
    let demo: () -> Void
    let camera: () -> Void
    let settings: () -> Void
    @LocalState private var russian = tr("en", "ru") == "ru"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WelcomeArt()
            HStack {
                Text(tr("Your first screenshot", "Первый снимок")).font(.system(size: 23, weight: .bold))
                Spacer()
                Button(russian ? "English" : "Русский") {
                    russian.toggle()
                    Preferences.store.set(russian ? "ru" : "en", forKey: "language")
                }.buttonStyle(.link)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(shortcut).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 8)
                        .padding(.vertical, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    Text(tr("Drag to select an area. Press Space to copy.", "Выделите область и нажмите пробел для копирования."))
                }
                if fallback {
                    Text(tr("\(Shortcut.preferred.title) is in use. Change the shortcut in Settings.",
                            "\(Shortcut.preferred.title) уже занято. Сочетание можно изменить в настройках."))
                        .foregroundStyle(.secondary)
                }
                Text(tr("Allow screen recording in macOS when prompted. Kadr captures still images only when you ask. Find it in the menu bar.",
                        "Разрешите запись экрана по запросу macOS. Kadr делает только снимки по вашей команде. Значок приложения останется в строке меню."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(action: settings) { Image(systemName: "gearshape") }
                    .help(tr("Settings", "Настройки"))
                Spacer()
                Button(tr("Camera", "Камера"), action: camera)
                Button(tr("Try a sample", "Демо"), action: demo)
                Button(tr("Take screenshot", "Сделать снимок"), action: start)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.padding(20).frame(width: 500).fixedSize(horizontal: false, vertical: true)
    }
}

private struct RecordButton: NSViewRepresentable {
    let label: String
    let change: (Shortcut) -> Void
    func makeNSView(context: Context) -> Recorder { Recorder(title: label, target: nil, action: nil) }
    func updateNSView(_ button: Recorder, context: Context) {
        button.change = change
        button.label = label
        if !button.recording { button.title = label }
    }

    final class Recorder: NSButton {
        var label = ""
        var recording = false
        var change: ((Shortcut) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            recording = true
            title = tr("Press keys…", "Нажмите клавиши…")
        }
        override func resignFirstResponder() -> Bool {
            recording = false
            title = label
            return super.resignFirstResponder()
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }
        override func keyDown(with event: NSEvent) {
            guard recording else { super.keyDown(with: event); return }
            window?.makeFirstResponder(nil)
            if event.keyCode != 53 { change?(Shortcut(code: event.keyCode, flags: event.modifierFlags)) }
        }
    }
}

struct SettingsView: View {
    @MainActor static var recordingShortcut: Bool {
        (NSApp.keyWindow?.firstResponder as? RecordButton.Recorder)?.recording == true
    }

    let register: (Shortcut, HotKey.Mode) -> Bool
    let start: () -> Void
    let demo: () -> Void
    let camera: () -> Void
    @LocalState var shortcut: String
    @LocalState var fallback: Bool
    @LocalState var cameraShortcut: String
    @LocalState var cameraFallback: Bool
    @LocalState var quickShortcut: String
    @LocalState var quickFallback: Bool
    var permissions: PermissionModel
    var reset: (KadrAccess?) -> Void
    var restart: () -> Void
    @LocalState var youtube = false
    @AppStorage("cameraDelay") private var cameraDelay = CameraDelay.standard
    var inSession = false
    var back: () -> Void = {}
    @LocalState private var folder = Preferences.folder
    @LocalState private var movies = Preferences.movieFolder
    @LocalState private var format = Preferences.format
    @LocalState private var error = ""
    @LocalState private var loginStatus = SMAppService.mainApp.status
    @LocalState private var loginError = ""
    @AppStorage("downscale") private var downscale = false
    @AppStorage("language") private var language = tr("en", "ru")
    private func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = ""
        do {
            if enabled {
                if service.status != .enabled && service.status != .requiresApproval { try service.register() }
            } else if service.status == .enabled { try service.unregister() }
        } catch { loginError = error.localizedDescription }
        loginStatus = service.status
        if enabled && loginStatus == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func update(_ candidate: Shortcut, mode: HotKey.Mode = .screen) {
        guard candidate.valid else {
            error = tr("Use ⌘, ⌥ or ⌃ with a key, or a function key.", "Нужна клавиша с ⌘, ⌥ или ⌃, либо F1–F16.")
            return
        }
        guard register(candidate, mode) else {
            error = tr("Shortcut in use. Try another one.", "Это сочетание занято. Выберите другое.")
            return
        }
        error = ""
        switch mode {
        case .quickMovie:
            quickShortcut = candidate.title
            quickFallback = false
        case .camera:
            cameraShortcut = candidate.title
            cameraFallback = false
        case .screen:
            shortcut = candidate.title
            fallback = false
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $youtube) {
                Text(tr("General", "Основные")).tag(false)
                Text(tr("YouTube & Zoom", "YouTube и Zoom")).tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 312).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button {
                        (NSApp.keyWindow as? SettingsWindow)?.collapse(nil)
                    } label: {
                        Image(systemName: "minus.circle").font(.system(size: 16))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(tr("Minimize to Kadr menu", "Свернуть в меню Kadr"))
                        .help(tr("Minimize to Kadr menu (⌘M)", "Свернуть в меню Kadr (⌘M)"))
                        .padding(.trailing, 16)
                }
            Divider()
            if youtube { YouTubeSettings(center: .shared) }
            else { general }
            Divider()
            HStack {
                Text("Kadr " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                    .foregroundStyle(.secondary)
                Spacer()
                if inSession {
                    Button(tr("Done", "Готово"), action: back)
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                } else {
                    Button(tr("Camera", "Камера"), action: camera)
                    Button(tr("Try a sample", "Демо"), action: demo)
                    Button(tr("Take screenshot", "Сделать снимок"), action: start)
                        .buttonStyle(.borderedProminent)
                }
            }.padding().background(Color(nsColor: .windowBackgroundColor))
        }.frame(width: 550, height: min(748, (NSScreen.main?.visibleFrame.height ?? 800) - 48))
        .onReceive(NotificationCenter.default.publisher(for: SettingsWindow.selectYouTube)) { note in
            if let window = note.object as? SettingsWindow, window.isKeyWindow { youtube = true }
        }
    }

    private var general: some View {
        Form {
                Section {
                    SaveFolderRow(label: tr("Screenshots & photos", "Снимки и фото"), icon: "photo",
                                  folder: $folder, defaultFolder: .desktopDirectory) { Preferences.folder = $0 }
                    SaveFolderRow(label: tr("Videos", "Видеозаписи"), icon: "video",
                                  folder: $movies, defaultFolder: Preferences.defaultMovieFolder) { Preferences.movieFolder = $0 }
                }
                Section {
                    PermissionPanel(model: permissions, reset: reset, restart: restart)
                        .disabled(inSession)
                    if inSession {
                        Text(tr("Finish editing or recording before resetting permissions.",
                                "Завершите редактирование или запись перед сбросом разрешений."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle(tr("Launch Kadr at login", "Запускать Kadr при входе в систему"),
                           isOn: Binding(get: { loginStatus == .enabled }, set: setLogin))
                        .toggleStyle(.checkbox)
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                            loginStatus = SMAppService.mainApp.status
                            if loginStatus == .enabled { loginError = "" }
                        }
                    if loginStatus == .requiresApproval {
                        Button(tr("Allow Kadr in Login Items…", "Разрешить Kadr в объектах входа…")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }.buttonStyle(.link)
                    } else if !loginError.isEmpty {
                        Text(loginError).foregroundStyle(.red)
                    }
                }
                if ReleaseUpdates.shared.available {
                    Section { UpdatePanel(updates: .shared) }
                }
                Section {
                    LabeledContent(tr("Capture shortcut", "Клавиши для снимка")) {
                        RecordButton(label: shortcut, change: { update($0) }).frame(width: 145, height: 26)
                        Button { update(.primary) } label: { Image(systemName: "arrow.counterclockwise") }
                            .help(tr("Restore ⇧⌘9", "Вернуть ⇧⌘9"))
                    }
                    if fallback {
                        Text(tr("\(Shortcut.preferred.title) is busy. Click the shortcut to change it.",
                                "\(Shortcut.preferred.title) занято. Нажмите на сочетание, чтобы изменить его."))
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent(tr("Camera shortcut", "Клавиши для камеры")) {
                        RecordButton(label: cameraShortcut, change: { update($0, mode: .camera) })
                            .frame(width: 145, height: 26)
                        Button { update(.camera, mode: .camera) } label: { Image(systemName: "arrow.counterclockwise") }
                            .help(tr("Restore ⇧⌘8", "Вернуть ⇧⌘8"))
                    }
                    if cameraFallback {
                        Text(tr("\(Shortcut.cameraPreferred.title) is in use.", "\(Shortcut.cameraPreferred.title) уже занято."))
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent(tr("Quick screen + camera", "Кружок записи")) {
                        RecordButton(label: quickShortcut, change: { update($0, mode: .quickMovie) })
                            .frame(width: 145, height: 26)
                        Button { update(.quickMovie, mode: .quickMovie) } label: { Image(systemName: "arrow.counterclockwise") }
                            .help(tr("Restore ⇧⌘7", "Вернуть ⇧⌘7"))
                    }
                    if quickFallback {
                        Text(tr("\(Shortcut.quickPreferred.title) is in use.", "\(Shortcut.quickPreferred.title) уже занято."))
                            .foregroundStyle(.secondary)
                    }
                    Picker(tr("Shutter delay", "Задержка фото"), selection: $cameraDelay) {
                        ForEach(CameraDelay.choices, id: \.self) { Text(CameraDelay.label($0)).tag($0) }
                    }.pickerStyle(.segmented)
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                    Picker(tr("Language", "Язык"), selection: $language) {
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }
                }
                Section {
                    Picker(tr("File format", "Формат файла"), selection: $format) {
                        ForEach(FileFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()) }
                    }.onChange(of: format) { _, value in Preferences.format = value }
                    Toggle(tr("Scale Retina screenshots down to 1×", "Уменьшать снимки Retina до 1×"), isOn: $downscale)
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("Space or ⌘C  Copy and close     Esc  Cancel",
                                "Пробел или ⌘C  Скопировать и закрыть     Esc  Отмена"))
                        Text(tr("⌘S  Save     ⌘Z  Undo     ⇧⌘Z  Redo",
                                "⌘S  Сохранить     ⌘Z  Отменить     ⇧⌘Z  Повторить"))
                        Text(tr("Hold A for a rectangle, Z for an arrow or Q to draw freehand. Move the pointer and release the key.",
                                "Зажмите A (Ф) для рамки, Z (Я) для стрелки или Q (Й) для карандаша. Ведите курсор и отпустите клавишу."))
                        HStack(spacing: 6) {
                            ForEach(Ink.allCases, id: \.rawValue) { ink in
                                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: ink.color))
                                    .frame(width: 13, height: 13)
                            }
                            Text(tr("Tap Shift or click the square to change color.",
                                    "Смена цвета — Shift или щелчок по квадрату."))
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
        }.formStyle(.grouped).scrollBounceBehavior(.basedOnSize)
    }
}

private struct SaveFolderRow: View {
    let label: String
    let icon: String
    @Binding var folder: URL
    let defaultFolder: URL
    let save: (URL) -> Void
    @LocalState private var problem = ""

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 19)
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                Text((folder.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(folder.path)
                if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.red) }
            }
            Spacer(minLength: 4)
            Button(tr("Choose…", "Выбрать…"), action: choose)
                .accessibilityLabel(tr("Choose folder", "Выбрать папку") + " · " + label)
            Menu {
                Button(tr("Show in Finder", "Открыть в Finder")) {
                    do {
                        if folder == Preferences.defaultMovieFolder {
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        }
                        guard NSWorkspace.shared.open(folder) else {
                            throw Failure(tr("Folder unavailable", "Папка недоступна"))
                        }
                        problem = ""
                    } catch { problem = error.localizedDescription }
                }
                Button(tr("Restore default", "Вернуть по умолчанию")) { select(defaultFolder) }
                    .disabled(folder.standardizedFileURL.path == defaultFolder.standardizedFileURL.path)
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 21)
                .accessibilityLabel(tr("Folder actions", "Действия с папкой") + " · " + label)
        }
    }

    private func select(_ url: URL) {
        problem = ""
        folder = url
        save(url)
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.message = label
        picker.prompt = tr("Choose", "Выбрать")
        picker.directoryURL = folder
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            problem = tr("Choose a writable folder.", "В эту папку нельзя записывать файлы.")
            return
        }
        select(url)
    }
}

struct SettingsButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape").font(.system(size: 16, weight: .medium))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Control.settings.title)
        .accessibilityLabel(tr("Kadr Settings", "Настройки Kadr"))
        .keyboardShortcut(",", modifiers: .command)
    }
}

// This is an ordinary document-level window, even when opened from a floating
// preview. The browser must remain usable while Google sign-in is pending.
@MainActor
final class SettingsWindow: NSWindow {
    func configure() {
        styleMask = [.titled, .closable, .miniaturizable]
        level = .normal
        isReleasedWhenClosed = false
        let minimize = standardWindowButton(.miniaturizeButton)
        minimize?.target = self
        minimize?.action = #selector(collapse(_:))
    }

    // Kadr runs as a menu-bar accessory with no Dock icon. Keep this window
    // and its SwiftUI state alive for a reopen, including a pending OAuth callback.
    private(set) var collapsed = false
    @objc func collapse(_ sender: Any?) {
        guard attachedSheet == nil else { return }
        collapsed = true
        orderOut(sender)
    }

    override func miniaturize(_ sender: Any?) { collapse(sender) }

    func reveal(youtube: Bool = false) {
        collapsed = false
        NSApp.activate()
        if isMiniaturized { deminiaturize(nil) }
        makeKeyAndOrderFront(nil)
        if youtube && attachedSheet == nil {
            NotificationCenter.default.post(name: Self.selectYouTube, object: self)
        }
    }

    static let selectYouTube = Notification.Name("Kadr.selectYouTube")

    func handleMinimize(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              event.keyCode == 46, attachedSheet == nil else { return false }
        collapse(nil)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleMinimize(event) || super.performKeyEquivalent(with: event)
    }
}
