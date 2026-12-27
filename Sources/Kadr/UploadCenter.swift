import AppKit
import Combine

@MainActor
final class UploadCenter: ObservableObject {
    static let shared = UploadCenter()
    @Published private(set) var library = UploadLibrary()
    @Published private(set) var accounts: [YouTubeAccount] = []
    @Published private(set) var connecting = false
    @Published private(set) var active: UUID?
    @Published private(set) var progress = 0.0
    @Published private(set) var retrying = false
    @Published var error = ""
    @Published private(set) var scanError = ""
    var notify: (String) -> Void = { _ in }

    private let location: URL
    let testVideoURL: URL?
    private let api: YouTubeAPI
    private let pasteboard: NSPasteboard
    private let readAccounts: () throws -> [YouTubeAccount]
    private let writeAccounts: ([YouTubeAccount]) throws -> Void
    private var login: GoogleLogin?
    private var connection: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var loaded = false
    private var running = false

    init(location: URL = UploadLibrary.location, api: YouTubeAPI = YouTubeAPI(),
         pasteboard: NSPasteboard = .general,
         testVideoURL: URL? = Bundle.main.url(forResource: "Kadr-test", withExtension: "mp4"),
         readAccounts: @escaping () throws -> [YouTubeAccount] = ChannelKeychain.load,
         writeAccounts: @escaping ([YouTubeAccount]) throws -> Void = ChannelKeychain.save) {
        self.location = location
        self.testVideoURL = testVideoURL?.resolvingSymlinksInPath()
        self.api = api
        self.pasteboard = pasteboard
        self.readAccounts = readAccounts
        self.writeAccounts = writeAccounts
    }

    var visibleJobs: [UploadJob] { library.jobs.filter { $0.state != .dismissed } }

    func start() {
        guard !loaded else { return }
        do {
            if FileManager.default.fileExists(atPath: location.path) {
                library = try JSONDecoder().decode(UploadLibrary.self, from: Data(contentsOf: location))
                accounts = try readAccounts()
            }
            loaded = true
            running = true
            watch()
            pump()
        } catch { report(error) }
    }

    func stop() {
        running = false
        watcher?.cancel()
        worker?.cancel()
        for id in Array(profileTasks.keys) { forgetProfile(id) }
        cancelLogin()
    }

    func report(_ problem: Error) {
        error = problem.localizedDescription
        notify(tr("Check YouTube in Kadr settings", "Проверьте YouTube в настройках Kadr"))
    }

    private func commit(_ updated: UploadLibrary) throws {
        guard loaded else { throw Failure(tr("Reopen Kadr and unlock the Keychain.", "Перезапустите Kadr и разблокируйте Связку ключей.")) }
        try updated.save(to: location)
        library = updated
    }

    // Sign-in lives in Settings, never in an attached modal sheet. A minimized
    // or closed window can return to this same pending browser flow.
    @Published private(set) var showingConnection = false
    @Published private(set) var grant: YouTubeAPI.Grant?
    @Published private(set) var confirming = false
    @Published var target = ""
    var openSettings: () -> Void = {}

    func beginSetup() {
        guard !showingConnection else { return }
        error = ""
        target = ""
        showingConnection = true
    }

    func requireChannel() -> Bool {
        guard accounts.isEmpty else { return true }
        beginSetup()
        openSettings()
        return false
    }

    func connect(_ client: GoogleClient, open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        guard !connecting, !confirming else { return }
        if !loaded { start() }
        guard loaded else { return }
        beginSetup()
        error = ""
        grant = nil
        connecting = true
        let browser = GoogleLogin()
        login = browser
        connection = Task { [self] in
            defer { connecting = false; login = nil; connection = nil }
            do {
                try Task.checkCancellation()
                let code = try await browser.signIn(client, open: open)
                let result = try await api.connect(client: client, code: code, verifier: browser.verifier, redirect: browser.redirect)
                try Task.checkCancellation()
                grant = result
                notify(tr("Choose a channel in Kadr", "Выберите канал в Kadr"))
            } catch is CancellationError {} catch { if !Task.isCancelled { report(error) } }
        }
    }

    func confirmChannel(_ id: String) {
        guard let grant, !connecting, !confirming,
              grant.channels.contains(where: { $0.id == id && $0.matches(target) }) else { return }
        error = ""
        confirming = true
        let requested = target
        connection = Task { [self] in
            defer { confirming = false; connection = nil }
            do {
                let account = try await api.confirm(grant, id: id, target: requested)
                try Task.checkCancellation()
                var next = accounts
                if let index = next.firstIndex(where: { $0.id == id }) { next[index] = account }
                else { next.append(account) }
                var updated = library
                for source in MovieSource.allCases where updated[source].options.channelID.isEmpty && updated[source].enabledSince == nil {
                    updated[source].options.channelID = account.id
                }
                try commit(updated)
                try writeAccounts(next)
                forgetProfile(id)
                accounts = next
                profileDates[id] = Date()
                self.grant = nil
                target = ""
                showingConnection = false
                notify("YouTube · " + account.label)
                pump()
            } catch is CancellationError {} catch { if !Task.isCancelled { report(error) } }
        }
    }

    func cancelLogin() {
        connection?.cancel()
        login?.cancel()
        grant = nil
        showingConnection = false
        target = ""
        error = ""
    }

    @Published private(set) var profileErrors = [String: String]()
    @Published private(set) var refreshing = Set<String>()
    private var profileDates = [String: Date]()
    private var profileTasks = [String: Task<Void, Never>]()

    func refreshProfiles(force: Bool = false) {
        guard running else { return }
        for account in accounts {
            let id = account.id
            guard profileTasks[id] == nil else { continue }
            if !force, let date = profileDates[id], Date().timeIntervalSince(date) < 900 { continue }
            refreshing.insert(id)
            profileErrors[id] = nil
            profileTasks[id] = Task { [weak self, api] in
                let result: Result<YouTubeChannel, Error>
                do { result = .success(try await api.profile(for: account)) }
                catch { result = .failure(error) }
                guard let self, !Task.isCancelled else { return }
                self.profileTasks[id] = nil
                self.refreshing.remove(id)
                guard let index = self.accounts.firstIndex(where: { $0.id == id && $0.refreshToken == account.refreshToken
                    && $0.client == account.client }) else { return }
                switch result {
                case .success(let profile):
                    self.accounts[index].profile = profile
                    self.profileDates[id] = Date()
                case .failure(let issue):
                    self.profileErrors[id] = issue.localizedDescription
                }
            }
        }
    }

    private func forgetProfile(_ id: String) {
        profileTasks.removeValue(forKey: id)?.cancel()
        refreshing.remove(id)
        profileDates[id] = nil
        profileErrors[id] = nil
    }

    func disconnect(_ id: String) {
        let next = accounts.filter { $0.id != id }
        var updated = library
        for source in MovieSource.allCases where updated[source].options.channelID == id {
            updated[source] = UploadRule(options: UploadOptions(source: source, channelID: "", title: source.rawValue))
        }
        let removed = updated.jobs.filter { $0.options.channelID == id }
        updated.jobs.removeAll { $0.options.channelID == id }
        // Never transfer a previously detected meeting to the next connected channel.
        if updated.folder != nil { updated.watchingSince = Date() }
        do {
            try commit(updated)
            if removed.contains(where: { $0.id == active }) { worker?.cancel() }
            watch()
            try writeAccounts(next)
            forgetProfile(id)
            accounts = next
        } catch { report(error) }
    }

    func defaults(for source: MovieSource, date: Date) -> UploadOptions {
        var options = library[source].options.dated(date)
        options.visibility = .privateOnly
        if options.channelID.isEmpty && accounts.count == 1 { options.channelID = accounts[0].id }
        return options
    }

    func setRule(_ options: UploadOptions, automatic: Bool) throws {
        if automatic && (!options.valid || !options.dated(Date()).valid ||
            !accounts.contains(where: { $0.id == options.channelID }) ||
            (options.source == .zoom && library.folder == nil)) {
            throw Failure(tr("Check channel, folder and title.", "Проверьте канал, папку и название."))
        }
        var next = library
        next[options.source] = UploadRule(options: options, enabledSince: automatic ? Date() : nil)
        try cancelAutomatic(in: &next, source: options.source)
    }

    func setFolder(_ folder: URL?) throws {
        var next = library
        next.jobs.removeAll { $0.state == .dismissed }
        next.folder = folder?.resolvingSymlinksInPath()
        next.watchingSince = folder == nil ? nil : Date()
        next.zoom.enabledSince = nil
        try cancelAutomatic(in: &next, source: .zoom)
        watch()
    }

    private func cancelAutomatic(in next: inout UploadLibrary, source: MovieSource) throws {
        var cancel = false
        for i in next.jobs.indices where next.jobs[i].automatic && next.jobs[i].options.source == source
            && next.jobs[i].state == .queued {
            if next.jobs[i].id == active { cancel = true }
            next.jobs[i].state = .failed
            next.jobs[i].error = tr("Automation changed. Resume manually if needed.",
                                    "Настройки изменились. При необходимости продолжите вручную.")
        }
        try commit(next)
        if cancel { worker?.cancel() }
    }

    func autoOptions(for source: MovieSource, started: Date) -> UploadOptions? {
        guard let since = library[source].enabledSince, started >= since else { return nil }
        return library[source].options.dated(started)
    }

    // Older builds let users select this same clip manually from another folder.
    // Compare just the small, unchanged sample candidates, never arbitrary meetings.
    private func isTestVideo(_ file: MovieFile) -> Bool {
        guard let testVideoURL else { return false }
        if file.url == testVideoURL { return true }
        guard file.url.lastPathComponent == testVideoURL.lastPathComponent,
              let sample = try? MovieFile(testVideoURL), file.size == sample.size,
              (try? file.verify()) != nil else { return false }
        return FileManager.default.contentsEqual(atPath: file.url.path, andPath: testVideoURL.path)
    }

    func channelTest(for channelID: String) -> UploadJob? {
        return library.jobs.first {
            $0.options.channelID == channelID && $0.state != .dismissed &&
            $0.options.visibility == .privateOnly && isTestVideo($0.file)
        }
    }

    func videoStatus(_ job: UploadJob) async throws -> YouTubeAPI.VideoStatus {
        guard job.state == .finished, let link = job.link,
              let account = accounts.first(where: { $0.id == job.options.channelID }) else {
            throw Failure(tr("Reconnect this channel.", "Подключите этот канал заново."))
        }
        return try await api.videoStatus(link: link, account: account)
    }

    func enqueueTest(for channelID: String) throws {
        guard let testVideoURL else {
            throw Failure(tr("Test video missing from Kadr.", "В приложении нет тестового видео."))
        }
        let options = UploadOptions(source: .kadr, channelID: channelID,
            title: tr("Kadr — private upload test (3 seconds)", "Kadr — проверка закрытой загрузки (3 секунды)"),
            visibility: .privateOnly)
        try enqueue(MovieFile(testVideoURL), options: options)
    }

    func enqueue(_ file: MovieFile, options: UploadOptions, automatic: Bool = false) throws {
        try file.verify()
        guard options.valid, accounts.contains(where: { $0.id == options.channelID }) else {
            throw Failure(tr("Select a connected YouTube channel.", "Выберите подключённый канал YouTube."))
        }
        var next = library
        // The bundled sample can be tested independently on each channel.
        // Real recordings keep the stricter single-destination duplicate guard.
        let sample = isTestVideo(file)
        if sample && (automatic || options.visibility != .privateOnly) {
            throw Failure(tr("Tests must be private and manual.", "Тест загружается только вручную с ограниченным доступом."))
        }
        let previous = sample ? channelTest(for: options.channelID) : next.jobs.first {
            $0.file == file && $0.state != .ready && $0.state != .dismissed
        }
        if let old = previous {
            if old.options.channelID != options.channelID {
                throw Failure(tr("This file is already listed for another channel. Remove its existing queue entry first.",
                                 "Файл уже привязан к другому каналу. Сначала уберите старую запись из очереди."))
            }
            if let link = old.link { copy(link); return }
            throw Failure(tr("Already in the YouTube queue. Check its status in Settings.",
                             "Запись уже в очереди YouTube. Проверьте её в настройках."))
        }
        if !sample { next.jobs.removeAll { $0.file == file } }
        next.jobs.insert(UploadJob(id: UUID(), file: file, options: options, automatic: automatic, state: .queued), at: 0)
        try commit(next)
        notify(tr("Queued for YouTube", "Добавлено в очередь YouTube"))
        pump()
    }

    func retry(_ id: UUID) {
        do {
            try update(id) { job in
                guard job.state == .failed else { return }
                try job.file.verify()
                job.error = nil
                job.state = .queued
                job.automatic = false
            }
            pump()
        } catch { report(error) }
    }

    func dismiss(_ id: UUID) {
        do {
            var next = library
            guard let index = next.jobs.firstIndex(where: { $0.id == id }) else { return }
            let file = next.jobs.remove(at: index).file
            if let folder = next.folder, file.url.path.hasPrefix(folder.path + "/") {
                // Remember only the local file identity until the folder changes.
                // Cancelling a Zoom upload must not enqueue it on the next scan.
                next.jobs.append(UploadJob(id: id, file: file,
                    options: UploadOptions(source: .zoom, channelID: "", title: ""),
                    automatic: false, state: .dismissed))
            }
            try commit(next)
            if active == id { worker?.cancel() }
        } catch { report(error) }
    }

    func copy(_ link: URL) {
        pasteboard.clearContents()
        if pasteboard.setString(link.absoluteString, forType: .string) {
            notify(tr("YouTube link copied", "Ссылка YouTube скопирована"))
        } else { notify(tr("Copy the link in YouTube settings", "Скопируйте ссылку в настройках YouTube")) }
    }

    private func update(_ id: UUID, _ action: (inout UploadJob) throws -> Void) throws {
        var next = library
        guard let i = next.jobs.firstIndex(where: { $0.id == id }) else { throw CancellationError() }
        try action(&next.jobs[i])
        next.jobs[i].updated = Date()
        try commit(next)
    }

    private func pump() {
        guard running, worker == nil, let job = library.jobs.last(where: { $0.state == .queued }) else { return }
        active = job.id
        progress = 0
        worker = Task { [self] in
            defer { active = nil; retrying = false; worker = nil; pump() }
            do {
                guard let account = accounts.first(where: { $0.id == job.options.channelID }) else {
                    throw Failure(tr("Reconnect this channel.", "Подключите этот канал заново."))
                }
                try job.file.verify()
                guard await job.file.playable() else { throw MovieFile.changed }
                var failures = 0
                while let current = library.jobs.first(where: { $0.id == job.id && $0.state == .queued }) {
                    try Task.checkCancellation()
                    do {
                        let link = try await api.upload(current, account: account, sessionCreated: { [self] session in
                            try Task.checkCancellation()
                            try update(job.id) { $0.session = session }
                        }, progress: { [self] fraction in progress = fraction })
                        try Task.checkCancellation()
                        try update(job.id) { $0.state = .finished; $0.session = nil; $0.link = link }
                        copy(link)
                        return
                    } catch is YouTubeAPI.TemporaryError where failures < 5 {
                        retrying = true
                        failures += 1
                        try await Task.sleep(for: .seconds(1 << failures))
                        retrying = false
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                do {
                    try update(job.id) {
                        $0.state = .failed
                        $0.error = error.localizedDescription
                        if error is YouTubeAPI.Expired { $0.session = nil }
                    }
                    notify(tr("YouTube upload stopped. Check the queue.", "Загрузка на YouTube остановлена. Проверьте очередь."))
                } catch {
                    // A read-only disk must not cause an endless start loop.
                    library.jobs.removeAll { $0.id == job.id }
                    report(error)
                }
            }
        }
    }

    private func watch() {
        watcher?.cancel()
        scanError = ""
        guard let folder = library.folder, let since = library.watchingSince else { return }
        watcher = Task { [weak self] in
            var scan = ZoomScan()
            while !Task.isCancelled {
                guard let known = self?.library.jobs.map(\.file) else { return }
                do {
                    let files = try await scan.scan(folder: folder, since: since, known: Set(known))
                    try Task.checkCancellation()
                    self?.scanError = ""
                    for file in files { try self?.foundZoom(file) }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.scanError = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }

    func foundZoom(_ file: MovieFile) throws {
        guard let since = library.watchingSince, file.created >= since,
              !library.jobs.contains(where: { $0.file == file }) else { return }
        if let options = autoOptions(for: .zoom, started: file.created) {
            try enqueue(file, options: options, automatic: true)
        } else {
            var next = library
            next.jobs.insert(UploadJob(id: UUID(), file: file, options: defaults(for: .zoom, date: file.created),
                                       automatic: false, state: .ready), at: 0)
            try commit(next)
            notify(tr("Zoom recording ready · Kadr → YouTube", "Запись Zoom готова · Kadr → YouTube"))
        }
    }
}
