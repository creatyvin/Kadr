import AppKit
import AVFoundation
import CoreImage
import ScreenCaptureKit

/// The latest desktop and camera images have a bounded lifetime even when encoding is slow.
/// The recording queue owns the encoder and the pause clock.
final class MovieCapture: NSObject, @unchecked Sendable, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "Kadr.movie", qos: .userInitiated)
    private let inputs = DispatchQueue(label: "Kadr.movie.inputs", qos: .userInitiated)
    private let lock = NSLock()
    private var camera: CGImage?
    private var desktop: CIImage?
    private var markup: MovieInkFrame?
    private var circle: CGRect
    private var screenFrame: CGRect?
    @MainActor private var router: DisplayRouter?
    private let layout: MovieLayout
    private let background = CGColor(gray: 0, alpha: 1)
    private let microphoneID: String?
    private let progress: @MainActor (Int) -> Void
    private let failure: @MainActor (String) -> Void
    private var writer: MovieWriter?
    private var timer: DispatchSourceTimer?
    private var lastSecond = -1
    private var reportedError = false
    private var audioSession: AVCaptureSession?
    @MainActor private var stream: SCStream?
    @MainActor private var closed = false

    init(camera: CGImage?, layout: MovieLayout, circle: CGRect, microphoneID: String?,
         progress: @escaping @MainActor (Int) -> Void, failure: @escaping @MainActor (String) -> Void) {
        self.camera = camera
        self.layout = layout
        self.circle = circle
        self.microphoneID = microphoneID
        self.progress = progress
        self.failure = failure
    }

    func updateMarkup(_ frame: MovieInkFrame?) { lock.withLock { markup = frame } }
    func updateCamera(_ frame: CGImage?) { lock.withLock { camera = frame } }
    @MainActor func moveCircle(_ frame: CGRect, on id: CGDirectDisplayID, display: CGRect) {
        router?.move(to: id, display: display, circle: frame)
    }

    @MainActor private func filter(for id: CGDirectDisplayID) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard !closed else { throw CancellationError() }
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw Failure(tr("Display unavailable.", "Монитор недоступен."))
        }
        // Exclude the whole application on every display, including future screenshot windows.
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let own = content.applications.first(where: { $0.processID == pid })
            ?? content.windows.compactMap({ $0.owningApplication }).first(where: { $0.processID == pid })
        else { throw Failure(tr("Could not isolate Kadr windows.", "Не удалось исключить окна Kadr из записи.")) }
        return SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
    }

    @MainActor func start(displayID: CGDirectDisplayID?, showsCursor: Bool) async throws {
        if let displayID {
            let filter = try await filter(for: displayID)
            let config = SCStreamConfiguration()
            config.width = Int(layout.size.width)
            config.height = Int(layout.size.height)
            config.showsCursor = showsCursor
            config.preservesAspectRatio = true
            config.scalesToFit = true
            config.backgroundColor = background
            config.capturesAudio = false
            config.queueDepth = 5
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB
            let sc = SCStream(filter: filter, configuration: config, delegate: self)
            try sc.addStreamOutput(self, type: .screen, sampleHandlerQueue: inputs)
            stream = sc
            try await sc.startCapture()
            if closed { try? await sc.stopCapture(); throw CancellationError() }
            router = DisplayRouter(initial: displayID) { [weak self] id in
                guard let self, !self.closed, let stream = self.stream else { throw CancellationError() }
                let next = try await self.filter(for: id)
                try await stream.updateContentFilter(next)
            } apply: { [weak self] screen, rect in
                guard let self, !self.closed else { return }
                self.lock.withLock {
                    self.screenFrame = screen
                    self.circle = rect
                }
            } failure: { [weak self] error in
                guard let self, !self.closed else { return }
                self.failure(CaptureIssue.screenError(error).message)
            }
        }
        if let microphoneID {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                inputs.async { [self] in
                    do { try startSound(microphoneID); continuation.resume() }
                    catch { continuation.resume(throwing: error) }
                }
            }
        }
        guard !closed else { throw CancellationError() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Kadr-" + UUID().uuidString + ".mp4")
        queue.async { [self] in
            do {
                writer = try MovieWriter(url: url, layout: layout, microphone: microphoneID != nil)
                let began = ProcessInfo.processInfo.systemUptime
                let source = DispatchSource.makeTimerSource(queue: queue)
                source.schedule(deadline: .now(), repeating: .nanoseconds(33_333_333), leeway: .milliseconds(2))
                source.setEventHandler { [weak self] in autoreleasepool { self?.tick(began) } }
                timer = source
                source.resume()
            } catch {
                try? FileManager.default.removeItem(at: url)
                report(error.localizedDescription)
            }
        }
    }

    private func startSound(_ id: String) throws {
        let problem = Failure(tr("Microphone unavailable. Turn it off or choose another input in Kadr.",
                                 "Микрофон недоступен. Выключите его или выберите другой в Kadr."))
        guard let device = MediaInput.devices(.audio).first(where: { $0.uniqueID == id }) else { throw problem }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else { throw problem }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw problem }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        guard session.isRunning else { throw problem }
        audioSession = session
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = sample.imageBuffer else { return }
        let frame = CIImage(cvPixelBuffer: buffer)
        lock.withLock { desktop = frame }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in self?.report(error.localizedDescription) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        do { try writer?.appendAudio(buffer, now: ProcessInfo.processInfo.systemUptime) }
        catch { report(error.localizedDescription) }
    }

    private func report(_ message: String) {
        guard !reportedError else { return }
        reportedError = true
        timer?.cancel()
        DispatchQueue.main.async { [failure] in failure(message) }
    }

    private func tick(_ began: TimeInterval) {
        guard let writer, !reportedError, !writer.hasFrames || writer.clock.running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let frame = lock.withLock { (camera, desktop, circle, screenFrame, markup) }
        do {
            try writer.append(camera: frame.0, desktop: frame.1, circle: frame.2, screen: frame.3, markup: frame.4, now: now)
            if !writer.hasFrames {
                if now - began > 5 {
                    report(tr("No screen frames received.", "Не удалось получить изображение экрана."))
                }
                return
            }
            let seconds = Int(writer.clock.elapsed(now))
            if microphoneID != nil && seconds >= 3 && !writer.wroteAudio {
                report(tr("The microphone sent no audio.", "Нет сигнала от микрофона."))
                return
            }
            if seconds != lastSecond {
                lastSecond = seconds
                DispatchQueue.main.async { [progress] in progress(seconds) }
            }
        } catch { report(error.localizedDescription) }
    }

    func setPaused(_ value: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async { [weak self] in self?.writer?.pause(value, at: now) }
    }

    @MainActor private func stopInputs() {
        closed = true
        stream?.stopCapture(completionHandler: { _ in })
        stream = nil
        router = nil
        inputs.async { [self] in
            audioSession?.stopRunning()
            audioSession = nil
        }
    }

    @MainActor func finish() async throws -> URL {
        let now = ProcessInfo.processInfo.systemUptime
        stopInputs()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                timer?.cancel()
                timer = nil
                guard let writer else {
                    continuation.resume(throwing: Failure(tr("No recording.", "Нет записи.")))
                    return
                }
                self.writer = nil
                writer.finish(at: now) { continuation.resume(with: $0) }
            }
        }
    }

    @MainActor func cancel() {
        stopInputs()
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            writer?.cancel()
            writer = nil
        }
    }
}
