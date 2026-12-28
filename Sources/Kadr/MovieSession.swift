import AppKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class MovieSession: ObservableObject {
    enum Phase: Equatable {
        case idle, preparing, recording, paused, stopping, ready
        var live: Bool { self == .recording || self == .paused }
    }

    @Published private(set) var phase: Phase = .idle {
        didSet { onChange?(phase) }
    }
    @Published private(set) var duration = 0
    var showsCursor: Bool {
        get { store.object(forKey: "movieShowsCursor") as? Bool ?? true }
        set { if !busy { store.set(newValue, forKey: "movieShowsCursor") } }
    }
    @Published private(set) var microphone: Bool
    @Published private(set) var microphones: [MediaInput]
    @Published private(set) var requestingMic = false
    @Published var issue: CaptureIssue? {
        didSet { if let issue { onError?(issue.message) } }
    }
    private let fixedMovieFolder: URL?
    // Resolve the current preference at save time, including in an open preview.
    var movieFolder: URL { fixedMovieFolder ?? Preferences.movieFolder }
    private let pasteboard: NSPasteboard
    private(set) var fileCopied: Bool?
    private let store: UserDefaults
    private let discover: () -> [MediaInput]
    private let requestAudio: () async -> Bool
    @Published private(set) var microphoneID: String?
    var input: MediaInput? { microphones.first { $0.id == microphoneID } }
    @Published private(set) var warning: String?
    @Published private(set) var poster: CGImage?
    var onChange: ((Phase) -> Void)?
    var onStop: (() -> Void)?
    var onSaved: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    var captureSource: (() -> CaptureSource?)?
    private var usage = RecordingUsage()
    private(set) var started = Date()
    var uploads: UploadCenter?
    private(set) var filename = ""
    private var capture: MovieCapture?
    private(set) lazy var markup = MovieMarkup(store: store) { [weak self] in self?.capture?.updateMarkup($0) }
    private var temporary: URL?
    private(set) var reviewPlayer: AVPlayer?
    private var startTask: Task<Void, Never>?
    private var token = UUID()

    init(store: UserDefaults = Preferences.store,
         microphones: @escaping () -> [MediaInput] = { MediaInput.available(.audio) },
         requestAudio: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) },
         movieFolder: URL? = nil, pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.fixedMovieFolder = movieFolder
        self.store = store
        discover = microphones
        self.requestAudio = requestAudio
        self.microphones = microphones()
        microphoneID = store.string(forKey: "microphoneUID")
        microphone = store.bool(forKey: "microphoneEnabled")
    }

    func refreshMicrophones() {
        microphones = discover()
    }

    func toggleMicrophone() async {
        refreshMicrophones()
        if microphone { await chooseMicrophone(nil) }
        else if let id = microphoneID ?? microphones.first?.id { await chooseMicrophone(id) }
        else { issue = .missingInput }
    }

    func chooseMicrophone(_ id: String?) async {
        guard !busy, !requestingMic else { return }
        issue = nil
        if let id {
            let session = token
            requestingMic = true
            defer { requestingMic = false }
            let granted = await requestAudio()
            guard token == session else { return }
            guard granted else {
                microphone = false
                store.set(false, forKey: "microphoneEnabled")
                issue = .microphone
                return
            }
            refreshMicrophones()
            guard microphones.contains(where: { $0.id == id }) else { issue = .missingInput; return }
            microphoneID = id
            store.set(id, forKey: "microphoneUID")
        }
        microphone = id != nil
        store.set(microphone, forKey: "microphoneEnabled")
    }

    var time: String { String(format: "%02d:%02d", duration / 60, duration % 60) }
    var busy: Bool { phase != .idle }

    func begin(camera: CameraModel, screen: NSScreen, circle: CGRect) {
        guard phase == .idle, !requestingMic, camera.canRecord else { return }
        issue = nil
        if microphone {
            refreshMicrophones()
            guard input != nil else { issue = .missingInput; return }
        }
        let audioID = microphone ? input?.id : nil
        let composite = camera.mode == .screen
        let displayID = screen.captureID
        if composite && displayID == nil { issue = CaptureIssue(tr("Display unavailable.", "Монитор недоступен.")); return }
        let pixels: CGSize
        if composite {
            pixels = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
        } else if let frame = camera.image {
            pixels = CGSize(width: frame.width, height: frame.height)
        } else { return }
        let layout = MovieLayout(source: pixels, display: composite ? screen.frame : nil)
        let session = UUID()
        token = session
        duration = 0
        usage = RecordingUsage()
        warning = nil
        phase = .preparing
        startTask = Task { [weak self, weak camera] in
            guard let self, let camera else { return }
            if audioID != nil {
                let allowed = await requestAudio()
                guard token == session else { return }
                if !allowed {
                    microphone = false
                    store.set(false, forKey: "microphoneEnabled")
                    startFailed(.microphone, session)
                    return
                }
            }
            guard token == session, phase == .preparing else { return }
            guard camera.canRecord else {
                startFailed(CaptureIssue(tr("Camera not ready.", "Камера ещё не готова.")), session)
                return
            }
            let engine = MovieCapture(camera: camera.image, layout: layout, circle: circle, microphoneID: audioID,
                progress: { [weak self] value in
                    guard let self, self.token == session else { return }
                    if self.phase == .preparing {
                        self.started = Date()
                        self.phase = .recording
                    }
                    if self.phase == .recording {
                        self.duration = value
                        self.usage.sample(self.captureSource?(), at: ProcessInfo.processInfo.systemUptime)
                    }
                }, failure: { [weak self] message in
                    guard let self, self.token == session else { return }
                    self.interrupt(message, camera: camera)
                })
            capture = engine
            do { try await engine.start(displayID: composite ? displayID : nil, showsCursor: showsCursor) }
            catch { startFailed(.screenError(error), session) }
        }
    }

    private func startFailed(_ reason: CaptureIssue, _ id: UUID) {
        guard id == token, phase == .preparing else { return }
        cancel()
        issue = reason
    }

    func updateCamera(_ image: CGImage?) { capture?.updateCamera(image) }
    func moveCircle(_ frame: CGRect, on screen: NSScreen) {
        guard phase.live, let id = screen.captureID else { return }
        capture?.moveCircle(frame, on: id, display: screen.frame)
    }

    func togglePause() {
        guard phase.live else { return }
        let pause = phase == .recording
        usage.sample(pause ? nil : captureSource?(), at: ProcessInfo.processInfo.systemUptime)
        capture?.setPaused(pause)
        phase = pause ? .paused : .recording
    }

    func interrupt(_ reason: String, camera: CameraModel) {
        if phase.live {
            warning = reason
            stop(camera: camera)
        } else if phase == .preparing { startFailed(CaptureIssue(reason), token) }
    }

    enum CloseChoice { case save, discard, cancel }

    // Only an explicit discard (or no recording) permits immediate closure.
    // Saving closes the window through onSaved, after the file exists.
    func requestClose(camera: CameraModel, choose: () -> CloseChoice) -> Bool {
        guard phase != .stopping else { return false }
        guard phase.live || hasMovie else { return true }
        let wasRecording = phase == .recording
        let wasPlaying = reviewPlayer?.rate ?? 0
        if wasRecording { togglePause() }
        reviewPlayer?.pause()
        switch choose() {
        case .save:
            if phase.live { stop(camera: camera, saveWhenReady: true) }
            else { save() }
        case .discard:
            return true
        case .cancel:
            if wasRecording && phase == .paused { togglePause() }
            if wasPlaying > 0 { reviewPlayer?.rate = wasPlaying }
        }
        return false
    }

    func stop(camera: CameraModel, saveWhenReady: Bool = false) {
        guard phase.live, let engine = capture else { return }
        let id = token
        usage.sample(nil, at: ProcessInfo.processInfo.systemUptime)
        filename = Files.name(started, source: usage.main)
        usage = RecordingUsage()
        poster = camera.image
        phase = .stopping
        camera.stop()
        capture = nil
        Task { [self] in
            do {
                let file = try await engine.finish()
                guard token == id else { try? FileManager.default.removeItem(at: file); return }
                temporary = file
                let auto = warning == nil ? uploads?.autoOptions(for: .kadr, started: started) : nil
                if (saveWhenReady || auto != nil) && persistMovie(upload: auto, automatic: true) { return }
                let player = AVPlayer(url: file)
                player.allowsExternalPlayback = false
                reviewPlayer = player
                poster = nil
                phase = .ready
            } catch {
                guard token == id else { return }
                warning = error.localizedDescription
                phase = .ready
            }
        }
    }

    var hasMovie: Bool { temporary != nil }

    private func releasePlayer() {
        reviewPlayer?.pause()
        reviewPlayer?.replaceCurrentItem(with: nil)
        reviewPlayer = nil
    }

    func save() {
        guard phase == .ready else { return }
        reviewPlayer?.pause()
        _ = persistMovie()
    }

    func saveAs() {
        saveAs { suggestion in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = suggestion.lastPathComponent
            panel.directoryURL = suggestion.deletingLastPathComponent()
            panel.level = .modalPanel
            return panel.runModal() == .OK ? panel.url : nil
        }
    }

    func saveAs(choose: (URL) -> URL?) {
        guard phase == .ready, hasMovie else { return }
        reviewPlayer?.pause()
        let suggestion = movieFolder.appendingPathComponent(filename).appendingPathExtension("mp4")
        guard let destination = choose(suggestion) else { return }
        _ = persistMovie(to: destination)
    }

    func saveForYouTube(_ options: UploadOptions) {
        guard phase == .ready, uploads != nil else { return }
        reviewPlayer?.pause()
        _ = persistMovie(upload: options)
    }

    private func persistMovie(to chosen: URL? = nil, upload: UploadOptions? = nil, automatic: Bool = false) -> Bool {
        guard let temporary else { return false }
        issue = nil
        do {
            let destination: URL
            if let chosen { destination = try Files.saveMovie(temporary, to: chosen) }
            else { destination = try Files.saveMovie(temporary, folder: movieFolder, base: filename) }
            self.temporary = nil
            releasePlayer()
            poster = nil
            phase = .idle
            // Upload flows have their own link clipboard. Local saves use Finder's file representation.
            fileCopied = upload == nil ? Files.copyMovie(destination, to: pasteboard) : nil
            RecentItem.add(destination)
            onSaved?(destination)
            if let upload, let uploads {
                do { try uploads.enqueue(MovieFile(destination), options: upload, automatic: automatic) }
                catch { uploads.report(error) }
            }
            return true
        } catch {
            issue = CaptureIssue(tr("Could not save the video. Try saving again. ",
                                    "Не удалось сохранить видео. Повторите сохранение. ") + error.localizedDescription)
            return false
        }
    }

    func cancel() {
        token = UUID()
        startTask?.cancel()
        startTask = nil
        usage = RecordingUsage()
        capture?.cancel()
        capture = nil
        releasePlayer()
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
        poster = nil
        phase = .idle
    }
}
