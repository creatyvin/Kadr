import AppKit
import CryptoKit
import SwiftUI

struct KadrRelease: Decodable, Sendable {
    struct Envelope: Decodable { let payload, signature: Data }
    struct Asset: Decodable, Sendable {
        let size: Int
        let sha256: String
        func matches(_ data: Data) -> Bool {
            size == data.count && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
        }
    }
    let version: String
    let channel: String
    let mac: Asset
    static let base = "https://github.com/creatyvin/Kadr/releases/"
    static let feed = URL(string: base + "latest/download/Kadr-update.json")!
    static let invalid = Failure(tr("Could not verify the update.", "Не удалось проверить обновление."))
    var url: URL { URL(string: Self.base + "download/v\(version)/Kadr-\(version)-macOS-Universal.dmg")! }

    static func number(_ string: String) throws -> Int {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw invalid }
        return try parts.reduce(0) { n, part in
            guard part.count <= 5, let value = Int(part), value >= 0, String(value) == part else { throw invalid }
            return n * 100000 + value
        }
    }

    static func verified(_ bytes: Data, pin: Data, current: String) throws -> Self? {
        guard bytes.count <= 16384 else { throw invalid }
        let env = try JSONDecoder().decode(Envelope.self, from: bytes)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: pin)
        guard key.isValidSignature(env.signature, for: env.payload) else { throw invalid }
        let item = try JSONDecoder().decode(Self.self, from: env.payload)
        guard item.channel == "Kadr-public-v1", (1...104857600).contains(item.mac.size),
              item.mac.sha256.count == 64, item.mac.sha256.allSatisfy(\.isHexDigit) else { throw invalid }
        return try number(item.version) > number(current) ? item : nil
    }

    static func fetch(_ url: URL, max: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 900
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (stream, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https",
              ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
                .contains(response.url?.host ?? ""), response.expectedContentLength <= max else { throw invalid }
        var data = Data()
        for try await byte in stream {
            guard data.count < max else { throw invalid }
            data.append(byte)
        }
        return data
    }
}

// Staging and swapping happen on the same volume. Only swap the running bundle
// at shutdown, after revalidating its replacement. No installer with root access.
struct StagedMacUpdate: Sendable {
    let candidate: URL
    let version: String
    let fingerprint: Data
    private static let fm = FileManager.default

    private static func run(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw KadrRelease.invalid }
    }
    static func digest(_ app: URL) throws -> Data {
        var hash = SHA256()
        func visit(_ dir: URL) throws {
            for name in try fm.contentsOfDirectory(atPath: dir.path).sorted() {
                let item = dir.appendingPathComponent(name)
                let props = try item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
                guard props.isSymbolicLink != true else { throw KadrRelease.invalid }
                hash.update(data: Data((item.path + "\0").utf8))
                if props.isDirectory == true {
                    try visit(item)
                } else if props.isRegularFile == true {
                    hash.update(data: Data(SHA256.hash(data: try Data(contentsOf: item))))
                } else { throw KadrRelease.invalid }
            }
        }
        try visit(app)
        return Data(hash.finalize())
    }

    static func prepare(_ item: KadrRelease, image: Data, target: URL) throws -> Self {
        guard item.mac.matches(image) else { throw KadrRelease.invalid }
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: target, create: true)
        let mount = work.appendingPathComponent("mounted")
        let file = work.appendingPathComponent("update.dmg")
        let candidate = work.appendingPathComponent("Kadr.app")
        try image.write(to: file, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: file) }
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                     "-mountpoint", mount.path, file.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path]) }
        try fm.copyItem(at: mount.appendingPathComponent("Kadr.app"), to: candidate)
        guard let b = Bundle(url: candidate), b.bundleIdentifier == "com.creatyvin.Kadr",
              b.infoDictionary?["CFBundleShortVersionString"] as? String == item.version,
              b.url(forResource: "UpdateKey", withExtension: "txt") != nil,
              b.url(forResource: "GoogleDesktop", withExtension: "json") == nil else { throw KadrRelease.invalid }
        try run("/usr/bin/codesign", ["--verify", "--strict", "--all-architectures", candidate.path])
        return try Self(candidate: candidate, version: item.version, fingerprint: digest(candidate))
    }

    func swap(with target: URL) throws {
        guard try Self.digest(candidate) == fingerprint,
              renamex_np(candidate.path, target.path, UInt32(RENAME_SWAP)) == 0 else { throw KadrRelease.invalid }
    }
}

@MainActor
final class ReleaseUpdates: ObservableObject {
    static let shared = ReleaseUpdates()
    private let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private let pin: Data? = {
        guard Bundle.main.url(forResource: "GoogleDesktop", withExtension: "json") == nil,
              let url = Bundle.main.url(forResource: "UpdateKey", withExtension: "txt"),
              let key = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Data(base64Encoded: key.trimmingCharacters(in: .whitespacesAndNewlines))
    }()
    var available: Bool { pin != nil }
    var mayRestart: () -> Bool = { false }
    @Published var automatic = Preferences.store.object(forKey: "automaticUpdates") as? Bool ?? true {
        didSet {
            Preferences.store.set(automatic, forKey: "automaticUpdates")
            if automatic { check() }
            else {
                task?.cancel()
                note = ""
            }
        }
    }
    @Published private(set) var busy = false
    @Published private(set) var note = ""
    @Published private(set) var staged: StagedMacUpdate?
    private var task: Task<Void, Never>?
    private var restart = false
    private var writable: Bool {
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        return ["/Applications", URL.homeDirectory.appendingPathComponent("Applications").path].contains(parent.path)
            && target.lastPathComponent == "Kadr.app" && FileManager.default.isWritableFile(atPath: parent.path)
            && FileManager.default.isWritableFile(atPath: target.path)
    }
    func start() {
        guard available else { return }
        if Preferences.store.bool(forKey: "updateFailed") {
            Preferences.store.removeObject(forKey: "updateFailed")
            note = tr("Could not install. Try again or use the DMG.", "Не удалось установить. Повторите или используйте DMG.")
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while let self {
                let last = Preferences.store.double(forKey: "lastUpdateCheck")
                let age = Date().timeIntervalSince1970 - last
                if automatic && (age >= 86400 || age < 0) { check() }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }
    func check() {
        guard let pin, !busy, staged == nil else { return }
        busy = true
        note = tr("Checking GitHub…", "Проверяем GitHub…")
        Preferences.store.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
        task = Task {
            defer { busy = false }
            do {
                let bytes = try await KadrRelease.fetch(KadrRelease.feed, max: 16384)
                guard let item = try KadrRelease.verified(bytes, pin: pin, current: current) else {
                    note = tr("Kadr is up to date.", "Установлена последняя версия.")
                    return
                }
                guard writable else {
                    note = tr("Install Kadr \(item.version) in Applications from the DMG.",
                              "Установите Kadr \(item.version) из DMG в «Программы».")
                    return
                }
                note = tr("Downloading Kadr ", "Загружаем Kadr ") + item.version + "…"
                let target = Bundle.main.bundleURL
                let image = try await KadrRelease.fetch(item.url, max: item.mac.size)
                try Task.checkCancellation()
                let result = try await Task.detached {
                    try StagedMacUpdate.prepare(item, image: image, target: target)
                }.value
                try Task.checkCancellation()
                staged = result
                note = ""
            } catch {
                if !Task.isCancelled {
                    note = tr("Could not check or validate the update. Try again later.",
                              "Не удалось получить или проверить обновление. Попробуйте позже.")
                }
            }
        }
    }
    func installNow() {
        guard mayRestart() else {
            note = tr("Finish capture, editing, sign-in or uploads first.",
                      "Завершите съёмку, редактирование, вход или передачу видео.")
            return
        }
        restart = true
        NSApp.terminate(nil)
    }
    func onQuit() {
        task?.cancel()
        guard let staged, automatic || restart, mayRestart(), writable else { return }
        let app = Bundle.main.bundleURL
        do {
            try staged.swap(with: app)
        } catch { Preferences.store.set(true, forKey: "updateFailed") }
        if restart {
            let launch = Process()
            launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            launch.arguments = ["-n", app.path]
            try? launch.run()
        }
    }
}

struct UpdatePanel: View {
    @ObservedObject var updates: ReleaseUpdates
    var body: some View {
        Toggle(tr("Update automatically on quit", "Обновлять автоматически при выходе"), isOn: $updates.automatic)
            .toggleStyle(.checkbox)
        Text(tr("Checks GitHub daily. Installs verified updates when you quit.",
                "Раз в сутки проверяем GitHub. Установка после проверки подписи, когда вы выйдете из Kadr."))
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            if let ready = updates.staged {
                Button(tr("Install \(ready.version) and restart", "Обновить до \(ready.version) и перезапустить")) {
                    updates.installNow()
                }
            } else {
                Button(tr("Check for updates", "Проверить обновления")) { updates.check() }.disabled(updates.busy)
            }
            Link(tr("Releases", "Все версии"), destination: URL(string: KadrRelease.base)!)
        }
        if !updates.note.isEmpty { Text(updates.note).font(.caption).foregroundStyle(.secondary) }
    }
}
