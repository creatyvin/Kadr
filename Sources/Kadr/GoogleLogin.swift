import AppKit
import CryptoKit
import Network
import Security

struct GoogleClient: Codable, Equatable {
    let client_id: String
    let client_secret: String

    // A distribution build contains only the shared desktop app registration.
    // A user's Google authorization always comes from a new PKCE browser flow.
    static let bundled: GoogleClient? = {
        let isPublic = Bundle.main.url(forResource: "UpdateKey", withExtension: "txt") != nil
        let resource = isPublic ? "KadrPublicOAuth" : "GoogleDesktop"
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? imported(data, publicBuild: isPublic)
    }()

    static func imported(_ data: Data, publicBuild: Bool = false) throws -> GoogleClient {
        struct Export: Decodable {
            struct Desktop: Decodable {
                let project_id: String?
                let client_id: String
                let client_secret: String
            }
            let installed: Desktop
        }
        guard let client = try? JSONDecoder().decode(Export.self, from: data).installed,
              !publicBuild || client.project_id == "kadr-public",
              client.client_id.hasSuffix(".apps.googleusercontent.com"),
              !client.client_secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure(tr("Choose the Desktop app JSON downloaded from Google Cloud.",
                             "Выберите JSON типа Desktop app из Google Cloud."))
        }
        // Never take endpoints or redirect URIs from an imported file.
        return GoogleClient(client_id: client.client_id, client_secret: client.client_secret)
    }
}

// Display data lives in memory. Keep the existing Keychain format and refresh
// even the channels connected by older versions without another browser login.
struct YouTubeChannel: Identifiable, Equatable {
    let id: String
    let name: String
    var customURL: String?
    var subscribers: UInt64?
    var hiddenSubscribers = false
    var thumbnail: URL?

    var shortID: String { "…" + id.suffix(6) }
    var label: String { [name, customURL, shortID].compactMap { $0 }.joined(separator: " · ") }
    var audience: String? {
        if hiddenSubscribers { return tr("Subscribers hidden", "Число подписчиков скрыто") }
        guard let n = subscribers else { return nil }
        let word: String
        switch (n % 100, n % 10) {
        case (11...14, _): word = "подписчиков"
        case (_, 1): word = "подписчик"
        case (_, 2...4): word = "подписчика"
        default: word = "подписчиков"
        }
        return n.formatted() + " " + tr(n == 1 ? "subscriber" : "subscribers", word)
    }

    func matches(_ requested: String) -> Bool {
        let value = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == id { return true }
        guard let handle = customURL, handle.hasPrefix("@") else { return false }
        return handle.caseInsensitiveCompare(value.hasPrefix("@") ? value : "@" + value) == .orderedSame
    }
}

struct YouTubeAccount: Codable, Identifiable {
    let id: String
    let name: String
    let client: GoogleClient
    let refreshToken: String
    private enum CodingKeys: String, CodingKey { case id, name, client, refreshToken }
    var profile: YouTubeChannel?
    var channel: YouTubeChannel { profile ?? YouTubeChannel(id: id, name: name) }
    var label: String { channel.label }
}

enum ChannelKeychain {
    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Preferences.identifier + ".YouTube",
        kSecAttrAccount as String: "channels"
    ]

    static func load() throws -> [YouTubeAccount] {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = item as? Data else { throw error(status) }
        return try JSONDecoder().decode([YouTubeAccount].self, from: data)
    }

    static func save(_ accounts: [YouTubeAccount]) throws {
        if accounts.isEmpty {
            let status = SecItemDelete(key as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound { throw error(status) }
            return
        }
        let attrs = [kSecValueData as String: try JSONEncoder().encode(accounts)]
        var status = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = attrs[kSecValueData as String]
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { throw error(status) }
    }

    private static func error(_ status: OSStatus) -> Failure {
        Failure(tr("Cannot access the macOS Keychain", "Нет доступа к Связке ключей macOS") + " (\(status))")
    }
}

// One short-lived listener, bound only to IPv4 loopback on a system-assigned port.
// The authorization code is exchanged using PKCE and is never shown or persisted.
@MainActor
final class GoogleLogin {
    let verifier = UUID().uuidString + UUID().uuidString
    let state = UUID().uuidString
    private var listener: NWListener?
    private var timeout: Task<Void, Never>?
    private var pending: CheckedContinuation<String, Error>?
    private(set) var redirect = ""

    func authorizationURL(_ client: GoogleClient, redirect: String) -> URL {
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        let prefix = "https://www.googleapis.com/auth/youtube."
        let parameters = ["client_id": client.client_id, "redirect_uri": redirect, "response_type": "code",
                          "scope": prefix + "upload " + prefix + "readonly", "state": state,
                          "code_challenge": challenge, "code_challenge_method": "S256",
                          "access_type": "offline", "prompt": "select_account consent"]
        url.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }

    func signIn(_ client: GoogleClient, open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
                timeoutSeconds: Int = 300) async throws -> String {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            server.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in
                    guard let self, let server = self.listener else { return }
                    switch status {
                    case .ready:
                        guard let port = server.port else { self.cancel(); return }
                        self.redirect = "http://127.0.0.1:\(port)/"
                        if !open(self.authorizationURL(client, redirect: self.redirect)) {
                            self.cancel()
                        }
                    case .failed(let error): self.finish(.failure(error))
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }
                Task { @MainActor in self?.receive(connection, buffer: Data()) }
            }
            server.start(queue: .main)
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if !Task.isCancelled {
                    self?.finish(.failure(Failure(tr("Google sign-in timed out.", "Истекло время входа в Google."))))
                }
            }
        }
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.listener != nil, let data, error == nil,
                      buffer.count + data.count <= 16384 else { connection.cancel(); return }
                let request = buffer + data
                guard let end = request.range(of: Data("\r\n".utf8)) else {
                    if done { connection.cancel() } else { self.receive(connection, buffer: request) }
                    return
                }
                let line = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                guard let result = self.parse(line) else { connection.cancel(); return }
                let message = tr("Return to Kadr to check the connection.", "Вернитесь в Kadr, чтобы проверить подключение.")
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" + message
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                self.finish(result)
            }
        }
    }

    func parse(_ line: String) -> Result<String, Error>? {
        let fields = line.split(separator: " ")
        guard fields.count == 3, fields[0] == "GET", fields[1].hasPrefix("/?"),
              let items = URLComponents(string: String(fields[1]))?.queryItems,
              items.first(where: { $0.name == "state" })?.value == state else { return nil }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            return .failure(Failure(tr("Google did not grant access.", "Google не предоставил доступ.")))
        }
        return .success(code)
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<String, Error>) {
        timeout?.cancel()
        listener?.cancel()
        listener = nil
        pending?.resume(with: result)
        pending = nil
    }
}
