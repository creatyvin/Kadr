import AVFoundation
import CoreImage
import Foundation

struct MediaInput: Identifiable, Equatable {
    let id: String
    let name: String

    static func devices(_ type: AVMediaType) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = type == .audio
            ? [.microphone, .external]
            : [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: type, position: .unspecified)
        var devices = discovery.devices.filter { $0.isConnected && !$0.isSuspended && $0.hasMediaType(type) }
        if let preferred = AVCaptureDevice.default(for: type), preferred.isConnected, !preferred.isSuspended {
            devices.removeAll { $0.uniqueID == preferred.uniqueID }
            devices.insert(preferred, at: 0)
        }
        return devices
    }

    static func available(_ type: AVMediaType) -> [MediaInput] {
        devices(type).map { MediaInput(id: $0.uniqueID, name: $0.localizedName) }
    }
}

enum CameraEvent {
    case frame(CGImage)
    case failed(String)
}

protocol CameraSource: AnyObject {
    func start(_ receive: @escaping @MainActor (CameraEvent) -> Void)
    func stop()
}

/// Session setup, frame processing and teardown stay on one serial queue.
/// The preview and the still use the same unmirrored frame, including its original pixels.
final class CameraStream: NSObject, CameraSource, AVCaptureVideoDataOutputSampleBufferDelegate {
    // A replacement session must wait until the previous device is released.
    private static let cameraQueue = DispatchQueue(label: "Kadr.camera", qos: .userInitiated)
    private let queue = CameraStream.cameraQueue
    private let deviceID: String?
    init(deviceID: String? = nil) { self.deviceID = deviceID; super.init() }
    private let pending = DispatchSemaphore(value: 1)
    private var receive: (@MainActor (CameraEvent) -> Void)?
    private var session: AVCaptureSession?
    private var output: AVCaptureVideoDataOutput?
    private var observations: [NSObjectProtocol] = []
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var lastFrameTime: TimeInterval = 0

    func start(_ receive: @escaping @MainActor (CameraEvent) -> Void) {
        queue.async { [self] in
            self.receive = receive
            do { try configure() }
            catch { fail(error.localizedDescription) }
        }
    }

    private func configure() throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw Failure(tr("Camera permission is required.", "Нужен доступ к камере."))
        }
        guard let camera = MediaInput.devices(.video).first(where: { deviceID == nil || $0.uniqueID == deviceID }) else {
            throw Failure(tr("Camera unavailable. Connect or choose a camera.",
                             "Камера недоступна. Подключите или выберите другую камеру."))
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = nil
        let failure = Failure(tr("Can't start the camera. Close other camera apps and try again.",
                                 "Не удалось запустить камеру. Закройте другие приложения с камерой и повторите попытку."))
        guard session.canAddInput(input) else { throw failure }
        session.addInput(input)
        for preset in [AVCaptureSession.Preset.hd1920x1080, .hd1280x720, .high] where session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
            break
        }
        guard session.canAddOutput(output) else { throw failure }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        self.output = output
        self.session = session
        output.setSampleBufferDelegate(self, queue: queue)
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                [weak self] _ in
                self?.interrupted()
            }
            observations.append(observer)
        }
        session.startRunning()
        if !session.isRunning { throw failure }
    }

    private func interrupted() {
        queue.async { [self] in
            fail(tr("Camera preview interrupted. Try again.", "Предпросмотр прерван. Запустите камеру ещё раз."))
        }
    }

    private func fail(_ message: String) {
        let callback = receive
        shutdown()
        DispatchQueue.main.async { callback?(.failed(message)) }
    }

    func stop() { queue.async { [self] in shutdown() } }

    private func shutdown() {
        receive = nil
        observations.forEach(NotificationCenter.default.removeObserver)
        observations.removeAll()
        output?.setSampleBufferDelegate(nil, queue: nil)
        if session?.isRunning == true { session?.stopRunning() }
        output = nil
        session = nil
    }

    static func frame(from buffer: CVPixelBuffer, context: CIContext) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer)
        return context.createCGImage(image, from: image.extent, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, deferred: false)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let receive, now - lastFrameTime >= 1.0 / 32,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              pending.wait(timeout: .now()) == .success else { return }
        lastFrameTime = now
        guard let frame = Self.frame(from: buffer, context: context) else {
            pending.signal()
            fail(tr("Could not read the camera image.", "Не удалось получить изображение с камеры."))
            return
        }
        DispatchQueue.main.async { [pending] in
            receive(.frame(frame))
            pending.signal()
        }
    }
}
