import AppKit
import AVFoundation
import AVKit
import CoreImage
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

extension Checks {
    static func movies() async throws {
        for origin in [CGPoint.zero, CGPoint(x: -1728, y: -120), CGPoint(x: 2560, y: 920)] {
            let frame = CGRect(origin: origin, size: CGSize(width: 1728, height: 1117))
            let visible = frame.insetBy(dx: 0, dy: 38)
            let panel = CameraDesign.lowerRight(in: visible)
            check(visible.contains(panel) && panel.maxX == visible.maxX - 16 && panel.minY == visible.minY + 20,
                  "lower right above Dock on any display")
            let box = CameraDesign.centered(in: frame, visible: visible)
            check(box.midX == frame.midX && box.midY == frame.midY, "preview centered across monitors")
            check(visible.contains(box) && box.width < 672 && box.height < 450, "compact camera frame")
        }
        let a = MediaInput(id: "one", name: "MacBook Air")
        let b = MediaInput(id: "two", name: "USB camera")
        var devices = [a, b]
        var chosen: [String?] = []
        var savedID = ""
        let first = FakeCamera(), second = FakeCamera()
        let model = CameraModel(delay: 0, status: { .authorized }, makeStream: { id in
            chosen.append(id)
            return id == b.id ? second : first
        }, discover: { devices }, preferredID: "missing", remember: { savedID = $0 })
        let photo = Sample.image(width: 640, height: 360)
        model.open()
        first.callback?(.frame(photo))
        check(chosen == ["one"] && model.countdown == nil, "default camera fallback")
        model.chooseMode(.video)
        check(model.countdown == nil, "switching mode cancels photo timer")
        model.chooseDevice(b.id)
        check(model.image == nil && savedID == "two" && first.stops == 1, "switch camera, release old device")
        first.callback?(.failed("old device"))
        second.callback?(.frame(photo))
        check(model.phase == .live && chosen == ["one","two"] && model.countdown == nil, "only new stream active")
        model.shutter()
        check(model.phase == .live, "no photo in video mode")
        model.chooseMode(.screen)
        check(model.countdown == nil, "no automatic screen recording")
        devices = [a]
        model.refreshDevices()
        check(second.stops == 1 && model.image == nil, "disconnect stops the old feed")
        model.chooseDevice(a.id)
        first.callback?(.frame(photo))
        check(model.phase == .live && model.selectedID == a.id, "recover without stale frames")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let oldItems = RecentItem.items
        defer {
            RecentItem.items = oldItems
            try? FileManager.default.removeItem(at: dir)
        }
        let output = dir.appendingPathComponent("Ролики")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func copiedFile() -> URL? {
            let objects = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            return objects?.first as? URL
        }
        board.setString("original", forType: .string)
        let movie = MovieSession(microphones: { [] }, movieFolder: output, pasteboard: board)
        guard let screen = NSScreen.main else { fatalError("No desktop session") }
        var error: String?
        movie.onError = { error = $0 }
        check(!movie.microphone && movie.phase == .idle, "mic and recording off by default")
        func shot(_ content: some View, name: String) throws {
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.displayIfNeeded()
            try cache(host, name: name)
        }
        try shot(BubbleView(camera: model, movie: movie, cancel: {}), name: "bubble-idle")
        var frames: [Bool] = []
        model.onFrame = { frames.append($0 != nil) }
        model.disableCamera()
        devices = [a, b]
        model.refreshDevices()
        model.chooseDevice(b.id)
        first.callback?(.frame(photo))
        check(model.phase == .off && model.selectedID == b.id && frames == [false],
              "picking a different camera while hidden leaves the feed off")
        model.open()
        second.callback?(.frame(photo))
        check(chosen.last == b.id && frames == [false, true], "re-enable starts the selected camera")
        model.chooseDevice(a.id)
        second.callback?(.frame(photo))
        first.callback?(.frame(photo))
        check(frames == [false, true, false, true], "switching inputs clears the old frame before the new video")
        model.onFrame = nil
        let offCamera = CameraModel(mode: .screen, status: { .denied }, makeStream: { _ in FakeCamera() })
        offCamera.open()
        offCamera.disableCamera()
        check(offCamera.canRecord, "screen-only recording does not require camera permission")
        try shot(BubbleView(camera: offCamera, movie: movie, cancel: {}), name: "bubble-off")
        offCamera.chooseMode(.video)
        check(!offCamera.canRecord, "camera-only video still needs a frame")
        try shot(CameraView(model: model, movie: movie), name: "screen-preview")
        let suite = "KadrTest." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let soundMovie = MovieSession(store: prefs, microphones: {
            [MediaInput(id: "USB", name: "USB Studio Microphone")]
        }, requestAudio: { true })
        check(soundMovie.showsCursor, "cursor is recorded by default")
        soundMovie.showsCursor = false
        check(!MovieSession(store: prefs, microphones: { [] }).showsCursor, "cursor preference persists")
        await soundMovie.chooseMicrophone("USB")
        try shot(CameraView(model: model, movie: soundMovie), name: "screen-with-mic")
        soundMovie.issue = CaptureIssue.screenError(NSError(domain: SCStreamErrorDomain, code: -3801))
        try shot(CameraView(model: model, movie: soundMovie), name: "screen-access")
        soundMovie.issue = nil
        model.chooseMode(.photo)
        check(model.countdown == nil, "no countdown on switching back to photo")
        try shot(CameraView(model: model, movie: movie), name: "photo-manual")
        model.chooseMode(.video)
        try shot(CameraView(model: model, movie: movie), name: "video-preview")
        var samples = 0
        movie.captureSource = {
            samples += 1
            return CaptureSource(app: "Chrome", title: "CRM")
        }
        movie.begin(camera: model, screen: screen, circle: .zero)
        for _ in 0..<120 where movie.phase == .preparing {
            first.callback?(.frame(photo))
            try await Task.sleep(for: .milliseconds(50))
        }
        check(movie.phase == .recording && error == nil, "live synthetic recording \(error ?? "")")
        func takeStill(_ expectedPhase: MovieSession.Phase) {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let window = CaptureWindow(screen: screen, snapshot: Snapshot(image: photo, size: screen.frame.size))
            let editor = Session(windows: [window], pasteboard: board)
            var finished = false
            editor.onFinish = { _ in finished = true }
            func key(_ code: UInt16, _ letter: String, _ flags: NSEvent.ModifierFlags = []) {
                window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: letter,
                    charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!)
            }
            key(0, "a", .command)
            key(49, " ")
            check(finished && board.data(forType: .png) != nil, "copy screenshot with Space while movie is open")
            check(movie.phase == expectedPhase && model.phase == .live, "copy leaves movie state intact")
            withExtendedLifetime(editor) {}
        }
        takeStill(.recording)
        movie.markup.move(to: screen)
        movie.markup.recording = true
        try shot(BubbleView(camera: model, movie: movie, cancel: {}), name: "movie-bubble")
        movie.markup.toggleDrawing()
        check(movie.markup.drawing, "repeat recording shortcut starts drawing")
        let drawPanel = NSApp.windows.first { $0.contentView is MovieInkView }
        check(drawPanel?.ignoresMouseEvents == false && drawPanel?.firstResponder is MovieInkView,
              "only the drawing panel accepts pointer strokes and keys")
        movie.markup.recording = false
        check(drawPanel?.ignoresMouseEvents == true, "paused annotation panel passes through mouse input")
        check(!movie.markup.drawing, "pausing releases the pointer")
        movie.markup.toggleDrawing()
        check(!movie.markup.drawing, "cannot capture the pointer while paused")
        movie.markup.stop()
        movie.togglePause()
        let beforePause = samples
        check(movie.phase == .paused && beforePause >= 1, "sample when recording starts")
        takeStill(.paused)
        try shot(CameraView(model: model, movie: movie), name: "video-paused")
        try await Task.sleep(for: .milliseconds(120))
        check(samples == beforePause, "pause stops activity sampling")
        movie.togglePause()
        check(movie.phase == .recording && samples > beforePause, "resume activity with recording")
        try await Task.sleep(for: .milliseconds(180))
        movie.stop(camera: model)
        check(model.phase == .closed && movie.phase == .stopping, "stop camera before save")
        for _ in 0..<100 where movie.phase == .stopping { try await Task.sleep(for: .milliseconds(50)) }
        check(movie.phase == .ready && movie.hasMovie && error == nil, "ready to export")
        check(movie.filename.hasSuffix(" — Chrome — CRM") && samples >= 2, "frozen movie filename")
        guard let player = movie.reviewPlayer else { fatalError("missing local player") }
        for _ in 0..<120 where player.currentItem?.status == .unknown {
            try await Task.sleep(for: .milliseconds(30))
        }
        check(player.currentItem?.status == .readyToPlay && player.rate == 0, "MP4 is ready for manual review without autoplay")
        let content = NSHostingView(rootView: CameraView(model: model, movie: movie))
        let preview = NSWindow(contentRect: CGRect(origin: .zero, size: CameraDesign.size),
                               styleMask: .borderless, backing: .buffered, defer: false)
        preview.contentView = content
        preview.isReleasedWhenClosed = false
        preview.center()
        preview.orderFrontRegardless()
        preview.displayIfNeeded()
        func findPlayer(_ view: NSView) -> AVPlayerView? {
            if let playerView = view as? AVPlayerView { return playerView }
            for child in view.subviews {
                if let match = findPlayer(child) { return match }
            }
            return nil
        }
        for _ in 0..<120 where findPlayer(content)?.isReadyForDisplay != true {
            try await Task.sleep(for: .milliseconds(30))
        }
        let embedded = findPlayer(content)
        check(embedded?.player === player && embedded?.controlsStyle == .inline, "native inline player in the camera window")
        check(embedded?.isReadyForDisplay == true, "AVKit can display the recorded frame")
        let sought = await player.seek(to: CMTime(seconds: 0.1, preferredTimescale: 600),
                                       toleranceBefore: .zero, toleranceAfter: .zero)
        check(sought && abs(player.currentTime().seconds - 0.1) < 0.04, "scrub the local MP4 before saving")
        player.isMuted = true
        player.play()
        for _ in 0..<100 where player.currentTime().seconds <= 0.12 { try await Task.sleep(for: .milliseconds(10)) }
        player.pause()
        check(player.currentTime().seconds > 0.12 && player.rate == 0, "local video plays and pauses")
        try cache(content, name: "video-ready")
        preview.orderOut(nil)
        var saves: [URL] = []
        movie.onSaved = { saves.append($0) }
        check(!movie.requestClose(camera: model) { .cancel } && movie.reviewPlayer === player && saves.isEmpty,
              "dismiss close prompt and return to the same player")
        let expected = dir.appendingPathComponent("другое имя.mp4")
        let suggested = output.appendingPathComponent(movie.filename + ".mp4")
        var destination: URL?
        var promptCount = 0
        movie.chooseDestination = { url, type in
            promptCount += 1
            check(url == suggested && type == .mpeg4Movie, "Save proposes the capture name in the video folder")
            return destination
        }
        movie.save()
        check(movie.hasMovie && movie.reviewPlayer === player && saves.isEmpty && board.string(forType: .string) == "original",
              "canceling Save preserves the player, clipboard and temporary file")
        destination = suggested
        try Data("blocked folder".utf8).write(to: output)
        movie.save()
        check(movie.phase == .ready && movie.hasMovie && movie.issue != nil && saves.isEmpty
              && movie.reviewPlayer === player && player.currentItem != nil, "failed save preserves playback and permits retry")
        check(board.string(forType: .string) == "original", "save error must not overwrite the pasteboard")
        try FileManager.default.removeItem(at: output)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        destination = expected
        let closeNow = movie.requestClose(camera: model) { .save }
        check(!closeNow && promptCount == 3 && saves == [expected] && FileManager.default.fileExists(atPath: expected.path),
              "Save from the close prompt asks for a destination before notifying the window")
        check(!movie.hasMovie && movie.reviewPlayer == nil && player.currentItem == nil && movie.issue == nil,
              "successful save releases temporary movie and player")
        check(RecentItem.items.first?.url == expected, "saved movie in Gallery")
        check(copiedFile() == expected && board.types?.contains(.fileURL) == true, "close and Save copies an actual file URL")
        movie.save()
        movie.cancel()
        check(saves.count == 1 && FileManager.default.fileExists(atPath: expected.path), "no duplicate save or deletion on close")

        for mode in ["button", "live", "discard", "cancelLive", "replace"] {
            let video = FakeCamera()
            let preview = CameraModel(mode: .video, status: { .authorized }, makeStream: { _ in video })
            preview.open()
            video.callback?(.frame(photo))
            let session = MovieSession(microphones: { [] }, movieFolder: output, pasteboard: board)
            board.clearContents()
            board.setString("sentinel", forType: .string)
            var urls: [URL] = []
            session.onSaved = { urls.append($0) }
            let chosen = dir.appendingPathComponent(mode == "replace" ? "button.mp4" : mode + ".mp4")
            var prompts = 0
            session.chooseDestination = { suggestion, type in
                prompts += 1
                check(type == .mpeg4Movie && suggestion.deletingLastPathComponent().standardizedFileURL == output.standardizedFileURL,
                      "the configured folder is only a starting point")
                return mode == "cancelLive" && prompts == 1 ? nil : chosen
            }
            session.begin(camera: preview, screen: screen, circle: .zero)
            for _ in 0..<120 where session.phase == .preparing { try await Task.sleep(for: .milliseconds(50)) }
            check(session.phase == .recording, "short test recording started")
            try await Task.sleep(for: .milliseconds(120))
            if mode == "live" || mode == "cancelLive" {
                check(!session.requestClose(camera: preview) { .cancel } && session.phase == .recording,
                      "cancel while recording resumes the live session")
                session.togglePause()
                check(!session.requestClose(camera: preview) { .cancel } && session.phase == .paused,
                      "cancel preserves a previous pause")
                check(!session.requestClose(camera: preview) { .save }, "finish the movie before closing")
            } else {
                session.stop(camera: preview)
            }
            for _ in 0..<100 where session.phase == .stopping { try await Task.sleep(for: .milliseconds(50)) }
            if mode == "discard" {
                let item = session.reviewPlayer
                check(session.requestClose(camera: preview) { .discard } && urls.isEmpty && prompts == 0, "discard does not save")
                session.cancel()
                check(!session.hasMovie && item?.currentItem == nil, "discard releases unsaved video")
                check(board.string(forType: .string) == "sentinel", "discard never copies a temporary file")
            } else {
                if mode != "live" {
                    check(session.phase == .ready && session.hasMovie && urls.isEmpty && session.reviewPlayer != nil,
                          "Stop or a canceled save on close opens the unsaved preview")
                    check(prompts == (mode == "cancelLive" ? 1 : 0) && board.string(forType: .string) == "sentinel",
                          "no clipboard change until confirmation")
                    session.save()
                }
                check(urls == [chosen] && prompts == (mode == "cancelLive" ? 2 : 1),
                      "each explicit Save uses one panel and writes exactly the confirmed destination")
                check(copiedFile() == urls[0] && board.types?.contains(.fileURL) == true, "chat pasteboard contains the saved MP4")
                check(RecentItem.items.first?.url == urls[0], "saved URL also in gallery")
                let tracks = try await AVURLAsset(url: urls[0]).loadTracks(withMediaType: .video)
                check(tracks.count == 1, "saved MP4 can be opened")
                session.cancel()
            }
        }

        let source = CGSize(width: 640, height: 360)
        let display = CGRect(x: -1280, y: 140, width: 1280, height: 720)
        let circle = CGRect(x: -1200, y: 220, width: 200, height: 200)
        let layout = MovieLayout(source: source, display: display)
        check(layout.outputCircle(circle) == CGRect(x: 40, y: 40, width: 100, height: 100), "circle in display coordinates")
        check(MovieLayout(source: CGSize(width: 3840, height: 2160)).size == CGSize(width: 1920, height: 1080), "HD cap")
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: layout.bounds)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: layout.bounds)
        let camera = CIContext().createCGImage(red, from: layout.bounds)!
        let desktopOnly = layout.compose(camera: nil, desktop: blue, circle: circle)
        let plain = CIContext().createCGImage(desktopOnly!, from: layout.bounds)!
        let pixel = NSBitmapImageRep(cgImage: plain).colorAt(x: 90, y: 270)!.usingColorSpace(.sRGB)!
        check(pixel.blueComponent > 0.9 && pixel.redComponent < 0.1, "disabling the camera removes the circle from the output")
        check(MovieLayout(source: source).compose(camera: nil, desktop: nil, circle: .zero) == nil,
              "camera-only video requires a real frame")
        check(Tool.held(for: 6) == .arrow && Tool.held(for: 0) == .rectangle && Tool.held(for: 12) == .freehand,
              "video and screenshot tools have the same physical keys")
        let click = MovieInkFrame.Click(point: CGPoint(x: 820, y: 440), start: 10)
        check(click.layer(at: 10.1) != nil && click.layer(at: 10.5) == nil, "click ring disappears")
        var painted: MovieInkFrame?
        let ink = MovieInkView(display: display, visible: display) { painted = $0 }
        ink.editing = true
        func strokeEvent(_ type: NSEvent.EventType, _ x: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 520), modifierFlags: [],
                               timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        ink.mouseDown(with: strokeEvent(.leftMouseDown, 400))
        ink.mouseDragged(with: strokeEvent(.leftMouseDragged, 600))
        ink.mouseUp(with: strokeEvent(.leftMouseUp, 800))
        ink.editing = false
        check(painted?.layers.count == 1, "returning to pointer preserves the annotation")
        ink.click(at: click.point)
        check(painted?.layers.count == 2, "click tile added above the stroke")
        ink.clearClicks()
        check(painted?.layers.count == 1, "stopping click highlights preserves drawings")
        ink.shutdown()
        var overlay = painted!
        overlay.layers.append(click.layer(at: 10.1)!)
        let wrongDisplay = layout.compose(camera: nil, desktop: blue, circle: .zero,
                                          screen: display.offsetBy(dx: 1280, dy: 0), markup: overlay)!
        let plainOther = CIContext().createCGImage(wrongDisplay, from: layout.bounds)!
        check(NSBitmapImageRep(cgImage: plainOther).colorAt(x: 300, y: 100)!.blueComponent > 0.9,
              "never move drawings to another monitor")
        let path = dir.appendingPathComponent("screen.mp4")
        let writer = try MovieWriter(url: path, layout: layout, microphone: true)
        try writer.append(camera: camera, desktop: nil, circle: circle, now: 0)
        check(!writer.hasFrames, "wait for first desktop frame")
        for i in 0..<32 {
            if i == 16 {
                writer.pause(true, at: 1.6)
                try writer.append(camera: camera, desktop: red, circle: circle, now: 3)
                check(abs(writer.clock.elapsed(5) - 1.6) < 0.001, "exclude paused interval")
                writer.pause(false, at: 5.6)
            }
            let t = Double(i) / 10 + (i >= 16 ? 4 : 0)
            let position = i < 16 ? circle : circle.offsetBy(dx: 800, dy: 0)
            try writer.append(camera: (9...13).contains(i) ? nil : camera, desktop: blue, circle: position,
                              markup: i < 16 ? overlay : nil, now: t)
            let tone = try pcm(at: t)
            try writer.appendAudio(tone, now: t + 0.1)
            try await Task.sleep(for: .milliseconds(14))
        }
        check(writer.wroteAudio, "PCM samples received")
        let url: URL = try await withCheckedThrowingContinuation { continuation in
            writer.finish(at: 7.2) { continuation.resume(with: $0) }
        }
        let existing = dir.appendingPathComponent("kept.mp4")
        let older = Data("previous file".utf8)
        try older.write(to: existing)
        let saved = try Files.saveMovie(url, folder: dir, base: "kept")
        try await uploads(saved, dir: dir)
        try check(Data(contentsOf: existing) == older, "a duplicate movie name never replaces an existing file")
        check(saved.lastPathComponent == "kept (2).mp4", "numbered filename on collision")
        let asset = AVURLAsset(url: saved)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let sound = try await asset.loadTracks(withMediaType: .audio)
        check(abs(duration.seconds - 3.2) < 0.16 && tracks.count == 1 && sound.count == 1, "MP4 audio/video duration \(duration.seconds)")
        let soundTime = try await sound[0].load(.timeRange)
        check(abs(soundTime.duration.seconds - 3.2) < 0.2, "audio follows pause \(soundTime.duration.seconds)")
        let reader = try AVAssetReader(asset: asset)
        let pcmOutput = AVAssetReaderTrackOutput(track: sound[0], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        reader.add(pcmOutput)
        check(reader.startReading(), "decode AAC")
        var peaks = [0, 0]
        while let sample = pcmOutput.copyNextSampleBuffer(), let data = sample.dataBuffer {
            let time = sample.presentationTimeStamp.seconds
            guard (0.25...1.35).contains(time) || (1.85...3.0).contains(time) else { continue }
            var buffer = [Int16](repeating: 0, count: data.dataLength / 2)
            let result = buffer.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            guard result == noErr else { throw Failure("decode audio sample") }
            let part = time < 1.6 ? 0 : 1
            for sample in buffer { peaks[part] = max(peaks[part], abs(Int(sample))) }
        }
        check(reader.status == .completed && peaks.allSatisfy { $0 > 2500 }, "audible AAC signal before and after pause")
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceAfter = CMTime(value: 2, timescale: 10)
        gen.requestedTimeToleranceBefore = CMTime(value: 2, timescale: 10)
        let middle = try await gen.image(at: CMTime(seconds: 1.1, preferredTimescale: 600)).image
        let noFace = NSBitmapImageRep(cgImage: middle).colorAt(x: 90, y: 270)!.usingColorSpace(.sRGB)!
        check(noFace.blueComponent > 0.8 && noFace.redComponent < 0.2, "encoded MP4 contains only the desktop during camera-off")
        for i in 0...1 {
            let frame = try await gen.image(at: CMTime(seconds: i == 0 ? 0.6 : 2.4, preferredTimescale: 600)).image
            let bitmap = NSBitmapImageRep(cgImage: frame)
            check(frame.width == 640 && frame.height == 360, "MP4 dimensions")
            func pixel(_ x: Int, _ y: Int) -> NSColor { bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)! }
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/markup-encoded-\(i).png"))
            let stroke = (98...102).map { pixel(300, $0).redComponent }.max()!
            let ring = (415...425).map { pixel($0, 140).greenComponent }.max()!
            check(i == 0 ? stroke > 0.35 && ring > 0.4 :
                  abs(stroke - pixel(300, 70).redComponent) < 0.06 && abs(ring - pixel(420, 70).greenComponent) < 0.06,
                  "drawings and click rings are in the encoded MP4, then clear (\(i) red \(stroke) green \(ring))")
            check(pixel(90 + i * 400, 270).redComponent > 0.8, "movable round camera in output")
            check(pixel(43 + i * 400, 224).blueComponent > 0.8, "round crop leaves corners unchanged")
            check(pixel(490 - i * 400, 270).blueComponent > 0.8, "no duplicate overlay or frozen screen")
        }
        let cancelled = dir.appendingPathComponent("cancelled.mp4")
        let other = try MovieWriter(url: cancelled, layout: MovieLayout(source: source), microphone: false)
        try other.append(camera: camera, desktop: nil, circle: .zero, now: 0)
        other.cancel()
        check(!FileManager.default.fileExists(atPath: cancelled.path), "cancel leaves no video")
    }

    private static func pcm(at time: TimeInterval) throws -> CMSampleBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        audio.frameLength = 4800
        for i in 0..<4800 { audio.floatChannelData![0][i] = Float(0.2 * sin(Double(i) * 2 * .pi / 100)) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                    makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
                    sampleCount: 4800, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                    sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr,
              let sample, CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
                    blockBufferMemoryAllocator: nil, flags: 0, bufferList: audio.audioBufferList) == noErr,
              CMSampleBufferSetDataReady(sample) == noErr else { throw Failure("PCM fixture") }
        return sample
    }
}
