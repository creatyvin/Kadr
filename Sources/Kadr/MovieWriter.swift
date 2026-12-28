import AVFoundation
import CoreImage
import Foundation

struct MovieLayout {
    let size: CGSize
    let display: CGRect?

    init(source: CGSize, display: CGRect? = nil) {
        self.display = display
        let ratio = min(1, 1920 / max(source.width, source.height))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * ratio / 2).rounded() * 2) }
        size = CGSize(width: even(source.width), height: even(source.height))
    }

    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    // Both the AppKit panel and Core Image use bottom-left coordinates.
    func outputCircle(_ circle: CGRect, on screen: CGRect? = nil) -> CGRect {
        guard let display = screen ?? display else { return .zero }
        // Keep the encoder size fixed while ScreenCaptureKit centers a differently shaped display.
        let scale = min(size.width / display.width, size.height / display.height)
        let side = (circle.width * scale).rounded()
        return CGRect(x: (bounds.midX + (circle.midX - display.midX) * scale - side / 2).rounded(),
                      y: (bounds.midY + (circle.midY - display.midY) * scale - side / 2).rounded(),
                      width: side, height: side)
    }

    private func fill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let scale = max(rect.width / image.extent.width, rect.height / image.extent.height)
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: rect.midX - image.extent.midX * scale,
                                          ty: rect.midY - image.extent.midY * scale)
        return image.transformed(by: transform).cropped(to: rect)
    }

    func compose(camera: CGImage?, desktop: CIImage?, circle: CGRect, screen: CGRect? = nil,
                 markup: MovieInkFrame? = nil) -> CIImage? {
        guard display != nil else { return camera.map { fill(CIImage(cgImage: $0), into: bounds) } }
        guard let desktop else { return nil }
        var background = fill(desktop, into: bounds)
        if let markup, markup.display == (screen ?? display) {
            let scale = min(size.width / markup.display.width, size.height / markup.display.height)
            for layer in markup.layers {
                let rect = layer.rect
                let t = CGAffineTransform(a: scale * rect.width / CGFloat(layer.image.width), b: 0,
                                          c: 0, d: scale * rect.height / CGFloat(layer.image.height),
                                          tx: bounds.midX + (rect.minX - markup.display.width / 2) * scale,
                                          ty: bounds.midY + (rect.minY - markup.display.height / 2) * scale)
                background = CIImage(cgImage: layer.image).transformed(by: t)
                    .composited(over: background).cropped(to: bounds)
            }
        }
        guard let camera else { return background }
        let face = CIImage(cgImage: camera)
        let rect = outputCircle(circle, on: screen)
        guard rect.width >= 4 else { return nil }
        let radius = rect.width / 2
        let border = max(1.5, radius * 0.025)
        func mask(_ r: CGFloat) -> CIImage {
            CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: rect.midX, y: rect.midY),
                "inputRadius0": r - 1, "inputRadius1": r,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])!.outputImage!.cropped(to: rect)
        }
        let white = CIImage(color: .white).cropped(to: rect)
        let video = fill(face, into: rect).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: white, kCIInputMaskImageKey: mask(radius - border)
        ])
        return video.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask(radius)
        ]).cropped(to: bounds)
    }
}

/// A monotonic timeline shared by video and microphone. Pauses take no space in the file.
struct MovieClock {
    private var start: TimeInterval?
    private var pausedAt: TimeInterval?
    private var skipped: TimeInterval = 0

    mutating func begin(_ now: TimeInterval) { start = now }
    var running: Bool { start != nil && pausedAt == nil }

    mutating func setPaused(_ value: Bool, at now: TimeInterval) {
        if value, pausedAt == nil { pausedAt = now }
        if !value, let pause = pausedAt {
            skipped += max(0, now - pause)
            pausedAt = nil
        }
    }

    func elapsed(_ now: TimeInterval) -> TimeInterval {
        guard let start else { return 0 }
        return max(0, (pausedAt ?? now) - start - skipped)
    }
}

/// Accessed only from the recording queue, including the microphone delegate.
final class MovieWriter {
    let url: URL
    private let layout: MovieLayout
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adapter: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AVAssetWriterInput?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private(set) var clock = MovieClock()
    private var lastVideo = CMTime.invalid
    private var audioOffset: CMTime?
    private var lastAudioEnd = CMTime.zero
    private(set) var wroteAudio = false
    private var segmentStart = CMTime.zero
    private let failure = Failure(tr("Could not encode the video. Check free disk space.",
                                     "Не удалось записать видео. Проверьте свободное место на диске."))

    init(url: URL, layout: MovieLayout, microphone: Bool) throws {
        self.url = url
        self.layout = layout
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let w = Int(layout.size.width), h = Int(layout.size.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(750_000, w * h * 4),
                AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoAllowFrameReorderingKey: false
            ]
        ])
        input.expectsMediaDataInRealTime = true
        video = input
        adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        guard writer.canAdd(input) else { throw failure }
        writer.add(input)
        if microphone {
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000
            ])
            sound.expectsMediaDataInRealTime = true
            guard writer.canAdd(sound) else { throw failure }
            writer.add(sound)
            audio = sound
        } else { audio = nil }
        guard writer.startWriting() else { throw writer.error ?? failure }
        writer.startSession(atSourceTime: .zero)
    }

    var hasFrames: Bool { lastVideo.isValid }

    func pause(_ value: Bool, at now: TimeInterval) {
        clock.setPaused(value, at: now)
        audioOffset = nil
        segmentStart = CMTime(seconds: clock.elapsed(now), preferredTimescale: 48000)
    }

    func append(camera: CGImage?, desktop: CIImage?, circle: CGRect, screen: CGRect? = nil,
                markup: MovieInkFrame? = nil, now: TimeInterval) throws {
        guard writer.status == .writing else { throw writer.error ?? failure }
        guard !hasFrames || clock.running, video.isReadyForMoreMediaData,
              let composite = layout.compose(camera: camera, desktop: desktop, circle: circle, screen: screen, markup: markup) else { return }
        let t = CMTime(seconds: clock.elapsed(now), preferredTimescale: 600)
        guard !hasFrames || t > lastVideo else { return }
        var pixelBuffer: CVPixelBuffer?
        guard let pool = adapter.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
              let buffer = pixelBuffer else { throw failure }
        context.render(composite, to: buffer, bounds: layout.bounds, colorSpace: space)
        guard adapter.append(buffer, withPresentationTime: t) else { throw writer.error ?? failure }
        if !hasFrames { clock.begin(now) }
        lastVideo = t
    }

    func appendAudio(_ sample: CMSampleBuffer, now: TimeInterval) throws {
        guard clock.running, let audio, audio.isReadyForMoreMediaData,
              sample.presentationTimeStamp.isNumeric,
              let description = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return }
        // PCM timing describes a single sample. Preserve the device cadence within each segment.
        let rate = Int32(asbd.pointee.mSampleRate.rounded())
        guard rate > 0 else { return }
        let current = CMTime(seconds: clock.elapsed(now), preferredTimescale: 48000)
        let duration = CMTime(value: Int64(sample.numSamples), timescale: rate)
        if audioOffset == nil {
            audioOffset = sample.presentationTimeStamp - max(lastAudioEnd, max(segmentStart, current - duration))
        }
        guard let offset = audioOffset else { return }
        let target = sample.presentationTimeStamp - offset
        // Adjacent PCM buffers can round to slightly different host clock ticks.
        guard target + duration > lastAudioEnd else { return }
        let pts = max(target, lastAudioEnd)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var adjusted: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
            sampleBuffer: sample, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &adjusted)
        guard status == noErr, let adjusted, audio.append(adjusted) else { throw writer.error ?? failure }
        wroteAudio = true
        lastAudioEnd = pts + duration
    }

    func finish(at now: TimeInterval, completion: @escaping (Result<URL, Error>) -> Void) {
        guard hasFrames, writer.status == .writing else {
            let error = writer.error ?? failure
            cancel()
            completion(.failure(error))
            return
        }
        let end = max(lastVideo + CMTime(value: 1, timescale: 30),
                      CMTime(seconds: clock.elapsed(now), preferredTimescale: 600))
        writer.endSession(atSourceTime: end)
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [self] in
            if writer.status == .completed { completion(.success(url)) }
            else {
                try? FileManager.default.removeItem(at: url)
                completion(.failure(writer.error ?? failure))
            }
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }
}
