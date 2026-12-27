import Foundation

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct YouTubeAPI {
    typealias Reply = (Data, HTTPURLResponse)
    private static let transport = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    var send: (URLRequest) async throws -> Reply = { request in
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw badReply }
        return (data, http)
    }
    private static var badReply: Failure { Failure(tr("Unexpected response from Google.", "Неожиданный ответ Google.")) }
    private static var reconnect: Failure { Failure(tr("Reconnect this channel in Kadr.", "Подключите этот канал в Kadr заново.")) }
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let startURL = URL(string: "https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status&notifySubscribers=false")!

    struct TemporaryError: LocalizedError {
        var errorDescription: String? { tr("Network or Google service unavailable.", "Сеть или сервис Google недоступны.") }
    }
    struct Expired: LocalizedError {
        var errorDescription: String? {
            tr("Upload session expired. Check YouTube Studio before uploading again.",
               "Сеанс истёк. Перед повторной загрузкой проверьте видео в YouTube Studio.")
        }
    }

    private func request(_ url: URL, method: String = "GET", token: String? = nil, body: Data? = nil,
                         type: String? = nil, headers: [String: String] = [:]) async throws -> Reply {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: 100)
        request.httpMethod = method
        request.httpBody = body
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let reply: Reply
        do { reply = try await send(request) }
        catch is URLError { try Task.checkCancellation(); throw TemporaryError() }
        try Task.checkCancellation()
        let status = reply.1.statusCode
        if (200...299).contains(status) || (method == "PUT" && status == 308) { return reply }
        if method == "PUT" && (status == 404 || status == 410) { throw Expired() }
        if status == 429 || status == 408 || status >= 500 { throw TemporaryError() }
        if status == 401 { throw Self.reconnect }
        let json = (try? JSONSerialization.jsonObject(with: reply.0)) as? [String: Any]
        let details = json?["error"] as? [String: Any]
        let reason = (details?["errors"] as? [[String: Any]])?.first?["reason"] as? String ?? json?["error"] as? String
        switch reason {
        case "accessNotConfigured", "serviceDisabled":
            throw Failure(tr("Enable YouTube Data API v3 for this Google Cloud project.",
                             "Включите YouTube Data API v3 в этом проекте Google Cloud."))
        case "quotaExceeded", "dailyLimitExceeded", "uploadLimitExceeded":
            throw Failure(tr("YouTube upload limit reached. Retry later.", "Достигнут лимит YouTube. Повторите позже."))
        case "invalid_grant", "invalid_client", "insufficientPermissions": throw Self.reconnect
        default:
            throw Failure(tr("Google declined the request", "Google отклонил запрос") + " (HTTP \(status)).")
        }
    }

    private struct Token: Decodable {
        let access_token: String
        let refresh_token: String?
        let scope: String?
    }

    private func token(_ client: GoogleClient, _ values: [String: String]) async throws -> Token {
        let arguments = values.merging(["client_id": client.client_id, "client_secret": client.client_secret]) { _, new in new }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let form = arguments.map { key, value in key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
            .joined(separator: "&")
        let (data, _) = try await request(Self.tokenURL, method: "POST", body: Data(form.utf8),
                                          type: "application/x-www-form-urlencoded")
        let token = try JSONDecoder().decode(Token.self, from: data)
        if let scope = token.scope {
            let permissions = scope.split(separator: " ")
            guard permissions.contains("https://www.googleapis.com/auth/youtube.upload"),
                  permissions.contains("https://www.googleapis.com/auth/youtube.readonly") else { throw Self.reconnect }
        }
        return token
    }

    private struct ChannelList: Decodable {
        struct Item: Decodable {
            struct Snippet: Decodable {
                struct Thumbnail: Decodable { let url: String }
                let title: String
                let customUrl: String?
                let thumbnails: [String: Thumbnail]?
            }
            struct Statistics: Decodable {
                let subscriberCount: String?
                let hiddenSubscriberCount: Bool?
            }
            let id: String
            let snippet: Snippet
            let statistics: Statistics?

            var profile: YouTubeChannel {
                let custom = snippet.customUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hidden = statistics?.hiddenSubscriberCount == true
                let image = ["default", "medium", "high"].compactMap { snippet.thumbnails?[$0]?.url }
                    .compactMap { URL(string: $0) }.first(where: YouTubeAPI.isChannelImage)
                return YouTubeChannel(id: id, name: snippet.title,
                    customURL: custom?.isEmpty == false ? custom : nil,
                    subscribers: hidden ? nil : statistics?.subscriberCount.flatMap(UInt64.init),
                    hiddenSubscribers: hidden, thumbnail: image)
            }
        }
        let items: [Item]?
        let nextPageToken: String?
    }

    static func isChannelImage(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let domain = url.host?.lowercased() else { return false }
        return [".ggpht.com", ".googleusercontent.com", ".ytimg.com"].contains { domain.hasSuffix($0) }
    }

    static func avatar(_ url: URL) async throws -> Data {
        guard isChannelImage(url) else { throw badReply }
        // Public thumbnail requests never carry the channel's bearer token.
        let (data, response) = try await transport.data(for: URLRequest(url: url, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType?.hasPrefix("image/") == true, data.count < 2_000_000 else { throw badReply }
        return data
    }

    private func channels(_ access: String) async throws -> [YouTubeChannel] {
        var url = URLComponents(string: "https://www.googleapis.com/youtube/v3/channels")!
        let query = [URLQueryItem(name: "mine", value: "true"), URLQueryItem(name: "maxResults", value: "50"),
                     URLQueryItem(name: "part", value: "snippet,statistics"),
                     URLQueryItem(name: "fields", value: "nextPageToken,items(id,snippet(title,customUrl,thumbnails),statistics(subscriberCount,hiddenSubscriberCount))")]
        var result = [YouTubeChannel]()
        var ids = Set<String>(), seenPages = Set<String>()
        url.queryItems = query
        while true {
            let (data, _) = try await request(url.url!, token: access)
            let page = try JSONDecoder().decode(ChannelList.self, from: data)
            for item in page.items ?? [] {
                guard !item.id.isEmpty else { throw Self.badReply }
                if ids.insert(item.id).inserted { result.append(item.profile) }
            }
            guard let next = page.nextPageToken, !next.isEmpty else { break }
            guard seenPages.insert(next).inserted, seenPages.count < 20 else { throw Self.badReply }
            url.queryItems = query + [URLQueryItem(name: "pageToken", value: next)]
        }
        guard !result.isEmpty else {
            throw Failure(tr("Google returned no YouTube channels. Check the owner account or create a channel first.",
                             "Google не вернул каналов YouTube. Войдите как владелец или создайте канал."))
        }
        return result
    }

    // One temporary Google grant. Nothing is written until the user picks a
    // channel. The ordinary videos.insert endpoint cannot target an arbitrary ID.
    struct Grant {
        let client: GoogleClient
        fileprivate let refresh: String
        let channels: [YouTubeChannel]
    }

    func connect(client: GoogleClient, code: String, verifier: String, redirect: String) async throws -> Grant {
        let response = try await token(client, ["code": code, "code_verifier": verifier, "redirect_uri": redirect,
                                               "grant_type": "authorization_code"])
        guard let refresh = response.refresh_token, !refresh.isEmpty else { throw Self.reconnect }
        return Grant(client: client, refresh: refresh, channels: try await channels(response.access_token))
    }

    func confirm(_ grant: Grant, id: String, target: String = "") async throws -> YouTubeAccount {
        guard let channel = grant.channels.first(where: { $0.id == id }), channel.matches(target) else {
            throw Self.reconnect
        }
        var account = YouTubeAccount(id: id, name: channel.name, client: grant.client,
                                     refreshToken: grant.refresh, profile: channel)
        // A refresh may resolve to another identity. Validate the credential
        // that will actually be saved, even for a single-channel response.
        account.profile = try await profile(for: account)
        guard account.channel.matches(target) else { throw Self.reconnect }
        return account
    }

    private func validated(_ account: YouTubeAccount) async throws -> (access: String, channel: YouTubeChannel) {
        let response = try await token(account.client, ["refresh_token": account.refreshToken, "grant_type": "refresh_token"])
        let list = try await channels(response.access_token)
        guard list.count == 1, let info = list.first, info.id == account.id else {
            throw Failure(tr("Google did not authorize this channel alone. Choose it on YouTube and sign in again.",
                             "Google не выдал отдельный доступ к выбранному каналу. Выберите его на YouTube и войдите снова."))
        }
        return (response.access_token, info)
    }

    func profile(for account: YouTubeAccount) async throws -> YouTubeChannel {
        try await validated(account).channel
    }

    private func authorized(_ account: YouTubeAccount) async throws -> String {
        try await validated(account).access
    }

    struct VideoStatus: Decodable {
        let privacyStatus: Visibility
        let uploadStatus: String

        var title: String {
            switch uploadStatus {
            case "processed": return tr("Processed", "Обработка завершена")
            case "uploaded": return tr("Uploaded, processing", "Загружено, идёт обработка")
            case "failed": return tr("Processing failed", "Ошибка обработки")
            case "rejected": return tr("Rejected", "Видео отклонено")
            case "deleted": return tr("Deleted", "Видео удалено")
            default: return uploadStatus
            }
        }
    }

    func videoStatus(link: URL, account: YouTubeAccount) async throws -> VideoStatus {
        struct List: Decodable {
            struct Item: Decodable {
                struct Snippet: Decodable { let channelId: String }
                let id: String
                let snippet: Snippet
                let status: VideoStatus
            }
            let items: [Item]
        }
        let id = link.lastPathComponent
        guard link.host == "youtu.be", id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
        else { throw Self.badReply }
        var url = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos")!
        url.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "part", value: "snippet,status"),
                          URLQueryItem(name: "fields", value: "items(id,snippet/channelId,status(privacyStatus,uploadStatus))")]
        let access = try await authorized(account)
        let (data, _) = try await request(url.url!, token: access)
        let items = try JSONDecoder().decode(List.self, from: data).items
        guard items.count == 1, let video = items.first, video.id == id, video.snippet.channelId == account.id else {
            throw Failure(tr("Video unavailable on this channel.", "Видео недоступно на этом канале."))
        }
        return video.status
    }

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host, ["www.googleapis.com", "youtube.googleapis.com", "upload.youtube.googleapis.com",
                                   "upload.googleapis.com"].contains(host) else { return false }
        return url.path == "/upload/youtube/v3/videos"
    }

    static func nextByte(_ range: String?, total: Int64) throws -> Int64 {
        guard let range else { return 0 }
        let prefix = "bytes=0-"
        guard range.hasPrefix(prefix), let last = Int64(range.dropFirst(prefix.count)), last >= 0, last < total else {
            throw badReply
        }
        return last + 1
    }

    // Only the server's acknowledgement advances the cursor. An existing session
    // always gets a status probe first, also after a lost final response.
    func upload(_ job: UploadJob, account: YouTubeAccount,
                sessionCreated: @MainActor (URL) throws -> Void,
                progress: @MainActor (Double) -> Void) async throws -> URL {
        let file = job.file, options = job.options
        guard account.id == options.channelID, options.valid else { throw Self.reconnect }
        try file.verify()
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        var access = try await authorized(account)
        var refreshed = Date()
        let session: URL
        if let existing = job.session {
            session = existing
        } else {
            let metadata = ["snippet": ["title": options.title, "description": options.description],
                            "status": ["privacyStatus": options.visibility.rawValue]]
            let (_, response) = try await request(Self.startURL, method: "POST", token: access,
                body: JSONSerialization.data(withJSONObject: metadata), type: "application/json; charset=UTF-8",
                headers: ["X-Upload-Content-Length": String(file.size), "X-Upload-Content-Type": "video/mp4"])
            guard let location = response.value(forHTTPHeaderField: "Location"),
                  let url = URL(string: location), Self.allowed(url) else { throw Self.badReply }
            session = url
            try await sessionCreated(url)
        }
        guard Self.allowed(session) else { throw Self.badReply }
        var probe = job.session != nil
        var offset: Int64 = 0
        while true {
            try Task.checkCancellation()
            try file.verify()
            if Date().timeIntervalSince(refreshed) > 3000 {
                access = try await authorized(account)
                refreshed = Date()
            }
            let body: Data, range: String
            if probe {
                body = Data()
                range = "bytes */\(file.size)"
            } else {
                let length = Int(min(8 * 1024 * 1024, file.size - offset))
                guard length > 0 else { throw Self.badReply }
                try handle.seek(toOffset: UInt64(offset))
                guard let chunk = try handle.read(upToCount: length), chunk.count == length else { throw MovieFile.changed }
                body = chunk
                range = "bytes \(offset)-\(offset + Int64(length) - 1)/\(file.size)"
            }
            let (data, response) = try await request(session, method: "PUT", token: access,
                body: body, type: "video/mp4", headers: ["Content-Range": range, "Content-Length": "\(body.count)"])
            if response.statusCode == 308 {
                let next = try Self.nextByte(response.value(forHTTPHeaderField: "Range"), total: file.size)
                guard probe || (next > offset && next <= offset + Int64(body.count)) else { throw TemporaryError() }
                offset = next
                probe = false
                await progress(Double(offset) / Double(file.size))
                continue
            }
            struct Video: Decodable { let id: String }
            let video = try JSONDecoder().decode(Video.self, from: data)
            guard video.id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
                  let link = URL(string: "https://youtu.be/" + video.id) else { throw Self.badReply }
            return link
        }
    }
}
