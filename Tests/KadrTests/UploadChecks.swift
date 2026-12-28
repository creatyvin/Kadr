import AppKit
import SwiftUI

// No Google requests, real tokens, user's clipboard or selected recording directories.
private final class FakeYouTube {
    let location = "https://www.googleapis.com/upload/youtube/v3/videos?upload_id=test"
    var initiated = 0
    var probes = 0
    var parts: [String] = []
    var content = Data()
    var metadata: [[String: [String: String]]] = []
    var pages = [String:String]()
    var channel = "work"
    var statusChannel = "work"
    var interruptOnce = false
    var expired = false

    func send(_ request: URLRequest) async throws -> YouTubeAPI.Reply {
        let url = request.url!
        func reply(_ code: Int, _ text: String = "", _ headers: [String: String] = [:]) -> YouTubeAPI.Reply {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!)
        }
        let body = request.httpBody ?? Data()
        if url.host == "oauth2.googleapis.com" && url.path == "/token" {
            let form = String(decoding: body, as: UTF8.self)
            precondition(form.contains("client_secret=secret%2Btest"))
            if form.contains("authorization_code") { precondition(form.contains("code_verifier=")) }
            return reply(200, #"{"access_token":"access","refresh_token":"refresh"}"#)
        }
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
        if url.path.hasSuffix("/channels") {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            precondition(items.contains { $0.name == "mine" && $0.value == "true" })
            precondition(items.contains { $0.name == "part" && $0.value == "snippet,statistics" })
            let key = items.first { $0.name == "pageToken" }?.value ?? ""
            if let body = pages[key] { return reply(200, body) }
            return reply(200, "{\"items\":[{\"id\":\"\(channel)\",\"snippet\":{\"title\":\"Work\"}}]}")
        }
        if request.httpMethod == "GET" && url.path.hasSuffix("/videos") {
            precondition(url.host == "www.googleapis.com" && url.query?.contains("id=abc123xyz_0") == true)
            return reply(200, #"{"items":[{"id":"abc123xyz_0","snippet":{"channelId":"\#(statusChannel)"},"status":{"privacyStatus":"private","uploadStatus":"processed"}}]}"#)
        }
        if request.httpMethod == "POST" {
            initiated += 1
            metadata.append(try JSONDecoder().decode([String: [String: String]].self, from: body))
            return reply(200, "", ["Location": location])
        }
        precondition(url.absoluteString == location && request.httpMethod == "PUT")
        if expired { return reply(410) }
        let range = request.value(forHTTPHeaderField: "Content-Range")!
        if range.hasPrefix("bytes */") {
            probes += 1
            return reply(308, "", content.isEmpty ? [:] : ["Range": "bytes=0-\(content.count - 1)"])
        }
        parts.append(range)
        if interruptOnce {
            interruptOnce = false
            content.append(body.prefix(100))
            throw URLError(.networkConnectionLost)
        }
        content.append(body)
        let total = Int(range.split(separator: "/").last!)!
        if content.count < total { return reply(308, "", ["Range": "bytes=0-\(content.count - 1)"]) }
        return reply(201, #"{"id":"abc123xyz_0"}"#)
    }
}

extension Checks {
    static func uploads(_ original: URL, dir: URL) async throws {
        let data = Data(#"{"installed":{"client_id":"test.apps.googleusercontent.com","client_secret":"secret+test","auth_uri":"https://example.com"}}"#.utf8)
        let client = try GoogleClient.imported(data)
        let registration = #"{"installed":{"client_id":"test.apps.googleusercontent.com","client_secret":"secret+test","project_id":"kadr-public"}}"#
        let team = registration.replacingOccurrences(of: "kadr-public", with: "kadr-desktop")
        check((try? GoogleClient.imported(Data(registration.utf8), publicBuild: true)) == client, "public Google sign-in")
        check((try? GoogleClient.imported(Data(team.utf8), publicBuild: true)) == nil, "reject team OAuth in public builds")
        check((try? GoogleClient.imported(data, publicBuild: true)) == nil, "require public project")
        check((try? GoogleClient.imported(Data(#"{"web":{}}"#.utf8))) == nil, "only desktop OAuth files")
        let login = GoogleLogin()
        let url = login.authorizationURL(client, redirect: "http://127.0.0.1:3123/")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        check(url.host == "accounts.google.com" && !url.absoluteString.contains(client.client_secret), "Google sign-in uses fixed endpoint")
        check(query.contains { $0.name == "code_challenge_method" && $0.value == "S256" }, "PKCE")
        let parameters = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        check(parameters["prompt"] == "select_account consent" && parameters["login_hint"] == nil
              && parameters["hd"] == nil, "let Google offer all available personal and work accounts")
        check(Set(parameters["scope"]?.split(separator: " ").map(String.init) ?? []) == [
            "https://www.googleapis.com/auth/youtube.readonly", "https://www.googleapis.com/auth/youtube.upload"
        ], "ask only for channel lookup and video upload")
        check(login.parse("GET /?code=wrong&state=bad HTTP/1.1") == nil, "unrelated OAuth callback rejected")
        try check(login.parse("GET /?state=\(login.state)&code=accepted HTTP/1.1")?.get() == "accepted", "local callback")
        let callback = try await login.signIn(client, open: { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let redirect = items.first { $0.name == "redirect_uri" }!.value!
            precondition(redirect.hasPrefix("http://127.0.0.1:"))
            let local = URL(string: redirect + "?code=local-test&state=" + login.state)!
            Task { _ = try? await URLSession.shared.data(from: local) }
            return true
        }, timeoutSeconds: 5)
        check(callback == "local-test", "receive a browser redirect on the local port without contacting Google")
        let server = FakeYouTube()
        let api = YouTubeAPI(send: server.send)
        try await channelChoice(client, dir: dir)
        let pending = try await api.connect(client: client, code: "ok", verifier: login.verifier, redirect: "http://127.0.0.1:3123/")
        let work = try await api.confirm(pending, id: "work")
        let home = YouTubeAccount(id: "home", name: "Личный", client: client, refreshToken: "home-token",
                                  profile: YouTubeChannel(id: "home", name: "Личный", customURL: "@personal", subscribers: 3))
        check(work.id == "work" && work.name == "Work", "read channel after login")
        check(!YouTubeAPI.allowed(URL(string: "https://www.googleapis.com.example.org/upload/youtube/v3/videos")!), "refuse unexpected hosts")
        check(!YouTubeAPI.allowed(URL(string: "http://www.googleapis.com/upload/youtube/v3/videos")!), "HTTPS required")
        try check(YouTubeAPI.nextByte("bytes=0-99", total: 250) == 100, "accepted range")
        check((try? YouTubeAPI.nextByte("bytes=2-10", total: 12)) == nil, "invalid range")
        var options = UploadOptions(source: .zoom, channelID: work.id, title: "Zoom")
        check(options.visibility == .privateOnly && options.valid, "private by default")
        options.title = "<bad>"
        check(!options.valid, "reject unsupported title characters")
        options.title = "Встреча"

        let folder = dir.appendingPathComponent("Zoom")
        let meeting = folder.appendingPathComponent("2026 Meeting")
        try FileManager.default.createDirectory(at: meeting, withIntermediateDirectories: true)
        let bytes = try Data(contentsOf: original)
        let video = meeting.appendingPathComponent("video123456789.mp4")
        let old = meeting.appendingPathComponent("zoom_0.mp4")
        try bytes.write(to: old)
        let start = Date()
        try await Task.sleep(for: .milliseconds(50))
        try bytes.write(to: video)
        try bytes.write(to: meeting.appendingPathComponent("other.mp4"))
        try Data("partial".utf8).write(to: meeting.appendingPathComponent("video2.mp4"))
        try FileManager.default.createSymbolicLink(at: meeting.appendingPathComponent("zoom_1.mp4"), withDestinationURL: original)
        let file = try MovieFile(video)
        var scan = ZoomScan()
        let first = try await scan.scan(folder: folder, since: start, known: [])
        check(first.isEmpty, "no immediate upload while Zoom may still be writing")
        let ready = try await scan.scan(folder: folder, since: start, known: [], now: Date().addingTimeInterval(15))
        check(ready == [file], "ready Zoom MP4 only, ignoring historical, partial, unrelated and linked files")
        let repeated = try await scan.scan(folder: folder, since: start, known: [file], now: Date().addingTimeInterval(30))
        check(repeated.isEmpty, "known recording not rediscovered")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var state = UploadLibrary()
        let location = dir.appendingPathComponent("Kadr/queue.json")
        state.watchingSince = start
        state.zoom.options = options
        state.kadr.options.channelID = home.id
        try state.save(to: location)
        var workProfile = work
        workProfile.profile = YouTubeChannel(id: work.id, name: "Work", customURL: "@work", subscribers: 29)
        var accounts = [home, workProfile]
        func makeCenter() -> UploadCenter {
            let center = UploadCenter(location: location, api: api, pasteboard: board,
                                      readAccounts: { accounts }, writeAccounts: { accounts = $0 })
            center.start()
            return center
        }
        func finish(_ center: UploadCenter) async throws {
            for _ in 0..<400 where center.active != nil { try await Task.sleep(for: .milliseconds(20)) }
            check(center.active == nil, "worker finished")
        }
        let center = makeCenter()
        defer { center.stop() }
        try center.foundZoom(file)
        try center.foundZoom(file)
        check(center.visibleJobs.count == 1 && center.visibleJobs[0].state == .ready && server.initiated == 0, "manual Zoom inbox")
        try center.setRule(state.kadr.options, automatic: true)
        check(center.autoOptions(for: .zoom, started: Date()) == nil, "independent automation")
        check(center.autoOptions(for: .kadr, started: Date())?.channelID == home.id, "personal default")
        check(center.autoOptions(for: .kadr, started: start) == nil, "no retroactive automation")
        check(center.defaults(for: .zoom, date: start).channelID == work.id, "work default")
        server.interruptOnce = true
        try center.enqueue(file, options: options)
        do { try center.enqueue(file, options: options); check(false, "duplicate upload accepted") } catch {}
        try await finish(center)
        check(server.initiated == 1 && server.probes == 1 && server.content == bytes, "recover interrupted transfer without duplicate bytes")
        check(server.parts.last?.hasPrefix("bytes 100-") == true, "resume from server offset")
        check(server.metadata[0]["status"]?["privacyStatus"] == "private", "explicitly private request")
        check(server.metadata[0]["snippet"]?["title"] == "Встреча", "user selected title")
        let link = "https://youtu.be/abc123xyz_0"
        check(board.string(forType: .string) == link && center.visibleJobs.first?.link?.absoluteString == link, "clipboard and persistent link")
        board.clearContents()
        try center.enqueue(file, options: options)
        check(server.initiated == 1 && board.string(forType: .string) == link, "no repeat upload")
        let saved = try Data(contentsOf: location)
        check(!String(decoding: saved, as: UTF8.self).contains("home-token"), "no credentials in queue")
        let restored = makeCenter()
        defer { restored.stop() }
        check(restored.visibleJobs.first?.link?.absoluteString == link && restored.visibleJobs.first?.file == file, "restore after restart")
        try uploadShots(restored, options: options)
        let source = try MovieFile(original)
        try restored.enqueue(source, options: state.kadr.options)
        try await finish(restored)
        check(restored.visibleJobs.first?.state == .failed && server.initiated == 1, "wrong channel must not receive the file")
        restored.disconnect(home.id)
        check(accounts.map(\.id) == [work.id] && restored.library.kadr.enabledSince == nil, "disconnect removes local access and auto-rule")
        try check(Data(contentsOf: original) == bytes, "original intact")
        try await kadrUploads(restored, server: server, board: board, dir: dir)
        let beforeZoom = server.initiated
        try restored.setFolder(folder)
        try restored.setRule(options, automatic: true)
        try await Task.sleep(for: .milliseconds(50))
        let newVideo = meeting.appendingPathComponent("zoom_5.mp4")
        try bytes.write(to: newVideo)
        server.content = Data()
        try restored.foundZoom(MovieFile(newVideo))
        try await finish(restored)
        check(restored.visibleJobs.first?.state == .finished && server.initiated == beforeZoom + 1, "automatic Zoom upload")
        let cancelled = meeting.appendingPathComponent("zoom_6.mp4")
        try bytes.write(to: cancelled)
        let cancelFile = try MovieFile(cancelled)
        try restored.foundZoom(cancelFile)
        let cancelID = restored.visibleJobs.first!.id
        restored.dismiss(cancelID)
        try restored.foundZoom(cancelFile)
        try await finish(restored)
        check(server.initiated == beforeZoom + 1 && !restored.visibleJobs.contains { $0.file == cancelFile },
              "cancelled Zoom recording stays cancelled after rescanning")
        try restored.setRule(options, automatic: false)
        try restored.setFolder(nil)
        try bytes.prefix(55).write(to: video)
        check((try? file.verify()) == nil, "do not send replaced files")
        let large = dir.appendingPathComponent("large.mp4")
        let payload = Data(repeating: 3, count: 8 * 1024 * 1024 + 128)
        try payload.write(to: large)
        var job = UploadJob(id: UUID(), file: try MovieFile(large), options: options, automatic: false, state: .queued)
        server.content = Data()
        let result = try await api.upload(job, account: work, sessionCreated: { _ in }, progress: { _ in })
        check(result.absoluteString == link && server.content == payload && server.parts.last?.hasPrefix("bytes 8388608-") == true,
              "bounded multipart transfer")
        job.session = URL(string: server.location)
        var recovery = UploadLibrary()
        recovery.jobs = [UploadJob(id: UUID(), file: source, options: options, automatic: false, state: .queued, session: job.session)]
        let restartPath = dir.appendingPathComponent("Restart/YouTube.json")
        try recovery.save(to: restartPath)
        server.content = bytes.prefix(23)
        let beforeRestart = server.initiated
        let resumed = UploadCenter(location: restartPath, api: api, pasteboard: board,
                                   readAccounts: { [work] }, writeAccounts: { _ in })
        resumed.start()
        try await finish(resumed)
        check(resumed.visibleJobs.first?.state == .finished && server.initiated == beforeRestart &&
              server.content == bytes, "relaunch resumes the stored upload session instead of creating another video")
        resumed.stop()
        let sampleURL = URL(fileURLWithPath: "Resources/Kadr-test.mp4")
        let sample = try MovieFile(sampleURL)
        let playable = await sample.playable()
        check(playable, "a playable test recording ships in Resources")
        let testLocation = dir.appendingPathComponent("Tests/YouTube.json")
        try state.save(to: testLocation)
        let test = UploadCenter(location: testLocation, api: api, pasteboard: board, testVideoURL: sampleURL,
                                readAccounts: { [home, work] }, writeAccounts: { _ in })
        test.start()
        defer { test.stop() }
        let baseline = server.initiated
        let before = test.library.zoom.options
        var unsafe = options
        unsafe.visibility = .unlisted
        do { try test.enqueue(sample, options: unsafe); check(false, "sample must stay private") } catch {}
        do { try test.enqueue(sample, options: options, automatic: true); check(false, "automatic test") } catch {}
        server.content = Data()
        try test.enqueueTest(for: work.id)
        try await finish(test)
        let workJob = test.channelTest(for: work.id)!
        check(workJob.state == .finished && workJob.options.visibility == .privateOnly && !workJob.automatic,
              "test checks the selected channel privately")
        let status = try await test.videoStatus(workJob)
        check(status.privacyStatus == .privateOnly && status.uploadStatus == "processed", "live video status")
        server.statusChannel = "different"
        do { _ = try await test.videoStatus(workJob); check(false, "wrong channel for video status") } catch {}
        try test.enqueueTest(for: work.id)
        check(server.initiated == baseline + 1, "same channel test is not duplicated")
        let alternate = dir.appendingPathComponent("Kadr-test.mp4")
        try FileManager.default.copyItem(at: sampleURL, to: alternate)
        try test.enqueue(MovieFile(alternate), options: workJob.options)
        check(test.visibleJobs.count == 1 && test.active == nil, "identical manual test from another folder reuses link")
        let legacy = UploadCenter(location: testLocation, api: api, pasteboard: board, testVideoURL: alternate,
                                  readAccounts: { [home, work] }, writeAccounts: { _ in })
        legacy.start()
        check(legacy.channelTest(for: work.id)?.link == workJob.link, "match a previous test across app locations")
        legacy.stop()
        server.channel = home.id
        server.content = Data()
        try test.enqueueTest(for: home.id)
        try await finish(test)
        check(test.visibleJobs.count == 2 && test.channelTest(for: home.id)?.state == .finished &&
              test.channelTest(for: work.id)?.link == workJob.link, "one bundled sample, separate results per channel")
        check(test.library.zoom.options == before && test.library.zoom.enabledSince == nil, "test leaves Zoom configuration alone")
        server.channel = work.id
        server.expired = true
        do {
            _ = try await api.upload(job, account: work, sessionCreated: { _ in }, progress: { _ in })
            check(false, "expired session retried without confirmation")
        } catch is YouTubeAPI.Expired {}
    }

    private static func channelChoice(_ client: GoogleClient, dir: URL) async throws {
        let server = FakeYouTube()
        let api = YouTubeAPI(send: server.send)
        let first = #"{"nextPageToken":"continue+1","items":[{"id":"work-a","snippet":{"title":"Twin","customUrl":"@work-a","thumbnails":{"default":{"url":"https://yt3.ggpht.com/image"}}},"statistics":{"subscriberCount":"0","hiddenSubscriberCount":false}}]}"#
        let second = #"{"items":[{"id":"work-b","snippet":{"title":"Twin","customUrl":"@work-b","thumbnails":{"default":{"url":"https://yt3.ggpht.com.example.com/pixel"}}},"statistics":{"subscriberCount":"29","hiddenSubscriberCount":false}}]}"#
        server.pages = ["": first, "continue+1": second]
        let grant = try await api.connect(client: client, code: "ok", verifier: "local", redirect: "http://127.0.0.1:3123/")
        check(grant.channels.map(\.id) == ["work-a","work-b"], "offer all authorized channels across pages")
        check(grant.channels[0].thumbnail?.host == "yt3.ggpht.com" && grant.channels[1].thumbnail == nil, "only YouTube avatar domains")
        check(grant.channels[0].audience == "0 подписчиков" && grant.channels[1].audience == "29 подписчиков", "explicit subscriber counts")
        check(grant.channels[1].matches(" @WORK-b ") && grant.channels[1].matches("work-b") && !grant.channels[1].matches("@work-a"), "handle or ID filter")
        do { _ = try await api.confirm(grant, id: "absent"); check(false, "unknown choice") } catch {}
        do { _ = try await api.confirm(grant, id: "work-b"); check(false, "ambiguous credentials") } catch {}
        server.pages = ["":second]
        do { _ = try await api.confirm(grant, id: "work-a"); check(false, "wrong account after refresh") } catch {}
        let work = try await api.confirm(grant, id: "work-b")
        check(work.id == "work-b" && work.channel.customURL == "@work-b", "confirm only a specific authorized channel")
        let legacy = try JSONDecoder().decode(YouTubeAccount.self, from: JSONEncoder().encode(work))
        check(legacy.id == work.id && legacy.profile == nil && legacy.refreshToken == work.refreshToken, "original Keychain format works")
        server.pages = ["":#"{"items":[{"id":"work-b","snippet":{"title":"Twin","customUrl":"OldPath"},"statistics":{"subscriberCount":"100","hiddenSubscriberCount":true}}]}"#]
        let hidden = try await api.profile(for: legacy)
        check(hidden.audience == "Число подписчиков скрыто" && hidden.subscribers == nil && !hidden.matches("@OldPath"), "respect hidden stats and legacy URLs")
        server.pages = ["":#"{"items":[]}"#]
        do { _ = try await api.profile(for: legacy); check(false, "missing channel") } catch {}
        let file = dir.appendingPathComponent("Login/YouTube.json")
        var state = UploadLibrary()
        let time = Date()
        state.zoom.options.channelID = "work-b"
        state.zoom.enabledSince = time
        state.kadr.options.channelID = "work-b"
        try state.save(to: file)
        var saved = [legacy]
        var writes = 0
        let center = UploadCenter(location: file, api: api, readAccounts: { saved }, writeAccounts: { saved = $0; writes += 1 })
        center.start()
        defer { center.stop() }
        func settle() async throws {
            for _ in 0..<300 where center.connecting || center.confirming || !center.refreshing.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            check(!center.connecting && !center.confirming && center.refreshing.isEmpty, "login finished")
        }
        func signIn() async throws {
            center.connect(client) { url in
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
                let redirect = items.first { $0.name == "redirect_uri" }!.value!
                let state = items.first { $0.name == "state" }!.value!
                let local = URL(string: redirect + "?code=local-test&state=" + state)!
                Task { _ = try? await URLSession.shared.data(from: local) }
                return true
            }
            try await settle()
        }
        server.pages = ["": second]
        center.refreshProfiles()
        try await settle()
        check(center.accounts.first?.channel.subscribers == 29 && writes == 0, "existing channels enriched without requiring login or changing credentials")
        center.beginSetup()
        var returnURL: URL?
        center.connect(client) { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let redirect = items.first { $0.name == "redirect_uri" }!.value!
            let state = items.first { $0.name == "state" }!.value!
            returnURL = URL(string: redirect + "?code=local-test&state=" + state)
            return true
        }
        for _ in 0..<150 where returnURL == nil { try await Task.sleep(for: .milliseconds(10)) }
        let waitView = NSHostingController(rootView: YouTubeSettings(center: center).frame(width: 550, height: 640))
        let waiting = SettingsWindow(contentViewController: waitView)
        waiting.configure()
        waiting.setContentSize(NSSize(width: 550, height: 640))
        waiting.contentView?.layoutSubtreeIfNeeded()
        waiting.displayIfNeeded()
        check(waiting.standardWindowButton(.miniaturizeButton)?.isEnabled == true && waiting.attachedSheet == nil
              && waiting.level == .normal && center.connecting, "waiting for browser in a normal minimizable window")
        try cache(waiting.contentView!, name: "youtube-wait")
        waiting.orderBack(nil)
        check(waiting.isVisible, "waiting window starts visible")
        waiting.standardWindowButton(.miniaturizeButton)?.performClick(nil)
        check(!waiting.isVisible && waiting.collapsed && center.connecting, "yellow button hides settings without cancelling login")
        waiting.orderBack(nil)
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: waiting.windowNumber, context: nil, characters: "m",
            charactersIgnoringModifiers: "m", isARepeat: false, keyCode: 46)!
        check(waiting.performKeyEquivalent(with: shortcut) && !waiting.isVisible && center.connecting,
              "Cmd-M leaves sign-in active")
        waiting.close()
        if let returnURL { _ = try? await URLSession.shared.data(from: returnURL) }
        try await settle()
        check(center.grant != nil && writes == 0, "return from Google still works after closing settings")
        center.cancelLogin()
        center.beginSetup()
        center.target = "@work-a"
        try await signIn()
        center.confirmChannel("work-b")
        try await settle()
        check(center.grant?.channels.count == 1 && writes == 0, "no automatic selection or saving mismatched target")
        center.cancelLogin()
        check(!center.showingConnection && center.grant == nil && saved.count == 1, "cancel pending sign-in")
        server.pages = ["": first.replacingOccurrences(of: #""thumbnails""#, with: #""ignored""#), "continue+1": second]
        try await signIn()
        let host = NSHostingView(rootView: YouTubeSettings(center: center).frame(width: 550, height: 640))
        let window = SettingsWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        window.configure()
        window.contentView = host
        window.displayIfNeeded()
        try cache(host, name: "youtube-choice")
        check(window.styleMask.contains(.miniaturizable) && window.level == .normal && window.attachedSheet == nil,
              "nonmodal settings during channel selection")
        center.confirmChannel("work-a")
        try await settle()
        check(writes == 0 && !center.error.isEmpty && center.showingConnection, "ambiguous refresh keeps picker open")
        server.pages = ["": #"{"items":[{"id":"work-a","snippet":{"title":"Twin","customUrl":"@work-a"},"statistics":{"subscriberCount":"0"}}]}"#]
        center.confirmChannel("work-a")
        try await settle()
        check(!center.showingConnection && writes == 1 && saved.map(\.id) == ["work-b", "work-a"], "explicit choice saved once")
        check(center.library.zoom.options == state.zoom.options && center.library.zoom.enabledSince == time &&
              center.library.kadr.options == state.kadr.options && server.initiated == 0, "new login cannot redirect automated uploads")
        center.beginSetup()
        try await signIn()
        check(writes == 1 && center.grant != nil, "even single authorized channel requires confirmation")
        let sameChannel = server.pages
        server.pages = ["": second]
        center.confirmChannel("work-a")
        try await settle()
        check(writes == 1 && center.grant != nil, "changed identity cannot replace an existing grant")
        server.pages = sameChannel
        center.confirmChannel("work-a")
        try await settle()
        check(writes == 2 && saved.count == 2, "reauthorization does not duplicate channels")
    }

    private static func kadrUploads(_ center: UploadCenter, server: FakeYouTube, board: NSPasteboard, dir: URL) async throws {
        let settings = UploadOptions(source: .kadr, channelID: "work", title: "Kadr")
        for mode in ["manual", "auto", "interrupt"] {
            try center.setRule(settings, automatic: mode != "manual")
            server.content = Data()
            board.clearContents()
            let video = FakeCamera()
            let camera = CameraModel(mode: .video, status: { .authorized }, makeStream: { _ in video })
            camera.open()
            video.callback?(.frame(Sample.image(width: 640, height: 360)))
            let session = MovieSession(microphones: { [] }, movieFolder: dir)
            session.uploads = center
            var saved: URL?
            session.onSaved = { saved = $0 }
            session.begin(camera: camera, screen: NSScreen.main!, circle: .zero)
            for _ in 0..<120 where session.phase == .preparing { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(200))
            if mode == "interrupt" { session.interrupt("interrupted", camera: camera) }
            else { session.stop(camera: camera) }
            for _ in 0..<100 where session.phase == .stopping { try await Task.sleep(for: .milliseconds(50)) }
            if mode != "auto" {
                check(session.phase == .ready && saved == nil && center.active == nil, "preview for manual or interrupted recording")
                if mode == "interrupt" {
                    session.cancel()
                    check(server.content.isEmpty && board.string(forType: .string) == nil, "interrupted movie never sent automatically")
                    continue
                }
                session.saveForYouTube(settings)
            }
            for _ in 0..<400 where center.active != nil { try await Task.sleep(for: .milliseconds(20)) }
            guard let saved else { fatalError("no local copy after upload") }
            try check(Data(contentsOf: saved) == server.content && !server.content.isEmpty, "Kadr upload matches durable local MP4")
            check(center.visibleJobs.first?.automatic == (mode == "auto") &&
                  board.string(forType: .string) == "https://youtu.be/abc123xyz_0", "Kadr stop to clipboard, \(mode)")
        }
    }

    private static func uploadShots(_ center: UploadCenter, options: UploadOptions) throws {
        func capture(_ view: some View, _ name: String) throws {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            window.displayIfNeeded()
            try cache(host, name: name)
            check(host.bounds.height < 720, "sheet fits on a laptop display")
        }
        try capture(YouTubeSettings(center: center).frame(width: 550, height: 640), "youtube-settings")
        try capture(ChannelTestForm(center: center, channel: center.accounts[0]), "youtube-test")
        try capture(UploadForm(center: center, options: options, automatic: true) { _ in }, "youtube-automatic")
        try capture(GoogleConnection(center: center).padding(22).frame(width: 498), "youtube-connect")
        let desktop = GoogleClient(client_id: "fixture.apps.googleusercontent.com", client_secret: "test")
        try capture(GoogleConnection(center: center, client: desktop).padding(22).frame(width: 498), "youtube-staff")
    }
}
