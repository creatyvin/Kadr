import AppKit
import AVFoundation
import SwiftUI

enum KadrAccess: String, CaseIterable {
    case screen = "ScreenCapture", camera = "Camera", microphone = "Microphone"

    var title: String {
        switch self {
        case .screen: return tr("Screen recording", "Запись экрана")
        case .camera: return tr("Camera", "Камера")
        case .microphone: return tr("Microphone", "Микрофон")
        }
    }

    var symbol: String {
        switch self {
        case .screen: return "display"
        case .camera: return "video"
        case .microphone: return "mic"
        }
    }

    @MainActor func open() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + rawValue)!)
    }

    var state: AccessState {
        switch self {
        case .screen: return CGPreflightScreenCaptureAccess() ? .allowed : .unconfirmed
        case .camera: return .media(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone: return .media(AVCaptureDevice.authorizationStatus(for: .audio))
        }
    }
}

enum AccessState {
    case allowed, notRequested, unconfirmed, denied, restricted

    static func media(_ status: AVAuthorizationStatus) -> Self {
        switch status {
        case .authorized: return .allowed
        case .notDetermined: return .notRequested
        case .denied: return .denied
        default: return .restricted
        }
    }

    var title: String {
        switch self {
        case .allowed: return tr("Allowed", "Разрешено")
        case .notRequested: return tr("Not requested", "Не запрошено")
        case .unconfirmed: return tr("Access unconfirmed", "Нет подтверждения")
        case .denied: return tr("Denied", "Запрещено")
        case .restricted: return tr("Restricted", "Ограничено")
        }
    }

    var canRequest: Bool { self == .notRequested || self == .unconfirmed }
}

@MainActor
final class PermissionModel: ObservableObject {
    @Published private(set) var states: [KadrAccess: AccessState] = [:]
    @Published private(set) var pending = false
    private let read: (KadrAccess) -> AccessState

    init(read: @escaping (KadrAccess) -> AccessState = { $0.state }) {
        self.read = read
        refresh()
    }

    func refresh() {
        states = Dictionary(uniqueKeysWithValues: KadrAccess.allCases.map { ($0, read($0)) })
    }

    func request(_ access: KadrAccess) async {
        guard !pending else { return }
        guard read(access).canRequest else { access.open(); return }
        pending = true
        defer { pending = false; refresh() }
        switch access {
        case .screen:
            if !CGRequestScreenCaptureAccess() { access.open() }
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
    }
}

enum PermissionReset {
    // All is scoped to this one bundle. Never fall back to a global reset.
    static func perform(_ access: KadrAccess?, bundleID: String?,
                        run: ([String]) throws -> Int32 = runTool) throws {
        guard let bundleID, bundleID == "com.creatyvin.Kadr" else {
            throw Failure(tr("Cannot verify the Kadr app identifier.", "Не удалось проверить идентификатор Kadr."))
        }
        let status = try run(["reset", access?.rawValue ?? "All", bundleID])
        guard status == 0 else {
            throw Failure(tr("macOS could not reset Kadr permissions. Check Privacy & Security.",
                             "macOS не удалось сбросить доступ Kadr. Проверьте раздел «Конфиденциальность и безопасность»."))
        }
    }

    private static func runTool(_ arguments: [String]) throws -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        return task.terminationReason == .exit ? task.terminationStatus : -1
    }

    @MainActor static func confirm(_ access: KadrAccess?) -> Bool {
        let alert = NSAlert()
        alert.messageText = access.map {
            tr("Reset Kadr access to \($0.title)?", "Сбросить разрешение Kadr «\($0.title)»?")
        } ?? tr("Reset all Kadr permissions?", "Сбросить все разрешения Kadr?")
        alert.informativeText = tr(
            "Kadr will restart and reopen Settings. You can grant access again there. Your files, shortcuts and other apps will be unaffected.",
            "Kadr перезапустится и снова откроет настройки. Там можно будет заново дать доступ. Файлы, сочетания клавиш и разрешения других приложений сохранятся.")
        alert.addButton(withTitle: tr("Cancel", "Отмена")).keyEquivalent = "\r"
        alert.addButton(withTitle: tr("Reset and restart", "Сбросить и перезапустить")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}

struct PermissionPanel: View {
    @ObservedObject var model: PermissionModel
    let reset: (KadrAccess?) -> Void
    let restart: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(tr("Permissions", "Разрешения")).font(.headline)
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(tr("Refresh permissions", "Обновить статусы"))
            }
            ForEach(KadrAccess.allCases, id: \.self) { access in
                let state = model.states[access] ?? .unconfirmed
                HStack(spacing: 7) {
                    Image(systemName: access.symbol).frame(width: 19).foregroundStyle(.secondary)
                    Text(access.title).frame(width: 101, alignment: .leading)
                    Image(systemName: state == .allowed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(state == .allowed ? Color.green : Color.orange)
                    Text(state.title).font(.callout)
                    Spacer(minLength: 0)
                    Button(state.canRequest ? tr("Request", "Запросить") : tr("Settings", "Настройки")) {
                        Task { await model.request(access) }
                    }.frame(minWidth: 85)
                    Button(tr("Reset…", "Сбросить…")) { reset(access) }
                        .help(tr("Reset Kadr access", "Сбросить разрешение Kadr") + " · " + access.title)
                }
            }
            if model.states[.screen] == .unconfirmed {
                Text(tr("Already enabled in macOS? Restart Kadr. If access is still missing, reset Screen Recording and request it again.",
                        "Если доступ уже включён в macOS, перезапустите Kadr. Если это не помогло, сбросьте «Запись экрана» и запросите доступ снова."))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button(tr("Reset all permissions…", "Сбросить все разрешения…")) { reset(nil) }
                    .foregroundStyle(.red)
                Spacer()
                Button(tr("Restart Kadr", "Перезапустить Kadr"), action: restart)
            }
        }
        .padding(.vertical, 3)
        .disabled(model.pending)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }
}
