import AppKit
import AVFoundation
import SwiftUI

enum CameraDelay {
    static let choices = [0, 3, 5, 10]
    static let standard = 0
    static var current: Int {
        let delay = Preferences.store.object(forKey: "cameraDelay") as? Int ?? standard
        return choices.contains(delay) ? delay : standard
    }
    static func label(_ seconds: Int) -> String {
        if seconds == 0 { return tr("Instant", "Сразу") }
        return "\(seconds)" + tr(" s", " с")
    }
}

enum PhotoSize: Int, CaseIterable {
    case original = 1, half = 2

    func label(_ image: CGImage) -> String {
        "\(image.width / rawValue) × \(image.height / rawValue)"
    }

    func apply(_ image: CGImage) throws -> CGImage {
        guard self != .original else { return image }
        let width = image.width / rawValue
        let height = image.height / rawValue
        let error = Failure(tr("Could not resize the photo.", "Не удалось изменить размер фотографии."))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw error }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw error }
        return result
    }
}

enum CameraMode: String, CaseIterable {
    case photo, video, screen

    var title: String {
        switch self {
        case .photo: return tr("Photo", "Фото")
        case .video: return tr("Video", "Видео")
        case .screen: return tr("Screen + camera", "Экран + камера")
        }
    }
}

@MainActor
final class CameraModel: ObservableObject {
    enum Phase: Equatable {
        case permission, waiting, denied, restricted, starting, live, off, failed(String), closed
    }

    @Published private(set) var phase: Phase = .permission
    @Published private(set) var image: CGImage?
    @Published private(set) var countdown: Int?
    @Published private(set) var mode: CameraMode
    @Published private(set) var devices: [MediaInput] = []
    @Published private(set) var selectedID: String?
    var onFrame: ((CGImage?) -> Void)?
    var onInterruption: ((String) -> Void)?
    let delay: Int
    @Published var size: PhotoSize = .original
    var onPhoto: ((CGImage) -> Void)?
    var onCancel: (() -> Void)?

    private let status: () -> AVAuthorizationStatus
    private let request: () async -> Bool
    private let makeStream: ((String?) -> CameraSource)
    private let discover: () -> [MediaInput]
    private let remember: (String) -> Void
    private var preferredID: String?
    private var stream: CameraSource?
    private var generation = 0
    private var timeout: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var lastFrameTime: TimeInterval = 0

    init(delay: Int = CameraDelay.current, mode: CameraMode = .photo, status: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         request: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .video) },
         makeStream: ((String?) -> CameraSource)? = nil,
         discover: (() -> [MediaInput])? = nil,
         preferredID: String? = nil, remember: ((String) -> Void)? = nil) {
        self.mode = mode
        self.discover = discover ?? (makeStream == nil ? { MediaInput.available(.video) } : { [] })
        self.preferredID = preferredID ?? (makeStream == nil ? Preferences.store.string(forKey: "cameraUID") : nil)
        self.remember = remember ?? { id in
            if makeStream == nil { Preferences.store.set(id, forKey: "cameraUID") }
        }
        self.delay = CameraDelay.choices.contains(delay) ? delay : CameraDelay.standard
        self.status = status
        self.request = request
        self.makeStream = makeStream ?? { CameraStream(deviceID: $0) }
    }

    var canRecord: Bool {
        (mode == .screen && phase == .off) || (mode != .photo && phase == .live && image != nil)
    }

    func disableCamera() {
        guard mode == .screen, phase != .closed else { return }
        stop(.off)
    }

    func chooseMode(_ newMode: CameraMode) {
        guard mode != newMode, phase != .closed else { return }
        cancelTimer()
        mode = newMode
        if phase == .off && mode != .screen { open() }
    }

    func refreshDevices() {
        guard phase != .closed, status() == .authorized else { return }
        devices = discover()
        if let selectedID, stream != nil, !devices.contains(where: { $0.id == selectedID }) {
            stop(.failed(tr("Camera disconnected. Select a camera to continue.",
                            "Камера отключена. Выберите камеру для продолжения.")))
        }
    }

    func chooseDevice(_ id: String) {
        guard phase != .closed, devices.contains(where: { $0.id == id }),
              selectedID != id || stream == nil else { return }
        preferredID = id
        remember(id)
        if phase == .off {
            selectedID = id
            return
        }
        stop(.starting)
        open()
    }

    func open() {
        guard phase != .closed, phase != .waiting, stream == nil else { return }
        switch status() {
        case .notDetermined: phase = .permission
        case .authorized: start()
        case .denied: phase = .denied
        default: phase = .restricted
        }
    }

    func authorize() async {
        guard phase == .permission else { return }
        phase = .waiting
        let allowed = await request()
        guard phase == .waiting else { return }
        if allowed { start() } else { phase = .denied }
    }

    private func start() {
        phase = .starting
        generation += 1
        let token = generation
        devices = discover()
        selectedID = devices.first(where: { $0.id == preferredID })?.id ?? devices.first?.id
        let source = makeStream(selectedID)
        stream = source
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        source.start { [weak self] event in
            guard let self, self.generation == token else { return }
            switch event {
            case .frame(let frame):
                self.lastFrameTime = ProcessInfo.processInfo.systemUptime
                self.image = frame
                self.onFrame?(frame)
                if self.phase != .live {
                    self.phase = .live
                }
            case .failed(let reason): self.stop(.failed(reason))
            }
        }
        // Do not leave an old frame available for capture if the camera stops delivering video.
        timeout = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.generation == token else { return }
                let age = ProcessInfo.processInfo.systemUptime - self.lastFrameTime
                if age > (self.phase == .starting ? 10 : 3) {
                    self.stop(.failed(tr("No image from the camera. Try again.",
                                         "Нет изображения с камеры. Попробуйте ещё раз.")))
                    return
                }
            }
        }
    }

    func shutter() {
        guard mode == .photo, phase == .live, image != nil else { return }
        if delay > 0 && countdown == nil { startTimer() }
        else { takePhoto() }
    }

    private func startTimer() {
        let seconds = delay
        countdown = seconds
        timer = Task { [weak self] in
            for n in (0..<seconds).reversed() {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.phase == .live, !Task.isCancelled else { return }
                if n == 0 { self.takePhoto() } else { self.countdown = n }
            }
        }
    }

    private func takePhoto() {
        guard phase == .live, let image else { return }
        guard ProcessInfo.processInfo.systemUptime - lastFrameTime < 1 else {
            stop(.failed(tr("The camera stopped responding.", "Камера перестала отвечать.")))
            return
        }
        do {
            let frame = try size.apply(image)
            stop(.closed)
            onPhoto?(frame)
        } catch { stop(.failed(error.localizedDescription)) }
    }

    func manualShutter() {
        cancelTimer()
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        countdown = nil
    }

    func stop(_ next: Phase = .closed) {
        generation += 1
        timeout?.cancel()
        timeout = nil
        cancelTimer()
        stream?.stop()
        stream = nil
        image = nil
        if next != .closed { onFrame?(nil) }
        phase = next
        if case .failed(let reason) = next { onInterruption?(reason) }
    }
}
