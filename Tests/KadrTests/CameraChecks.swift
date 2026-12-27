import AppKit
import AVFoundation
import CoreImage
import SwiftUI

final class FakeCamera: CameraSource {
    var callback: (@MainActor (CameraEvent) -> Void)?
    var starts = 0
    var stops = 0
    func start(_ receive: @escaping @MainActor (CameraEvent) -> Void) {
        callback = receive
        starts += 1
    }
    func stop() { stops += 1 }
}

extension Checks {
    static func photoEditor() throws {
        let photo = Sample.image(width: 1920, height: 1080)
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 710)
        let safe = CGRect(x: 0, y: 0, width: 1000, height: 690)
        let snapshot = Snapshot.photo(photo, fitting: safe.size)
        let view = Overlay(snapshot: snapshot, usable: safe, photoScreen: bounds)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        let imageRect = snapshot.canvas.bounds
        check(view.selection == imageRect, "whole photo selected")
        check(view.bounds.contains(imageRect) && view.bounds.minX < 0 && view.bounds.minY < 0, "room around photo")
        let footer = view.tools
        check(footer.frame.maxY < imageRect.minY && view.bounds.contains(footer.frame), "one row below photo")
        func visible() -> Set<Control> { Set(footer.buttons.values.filter { !$0.isHidden }.map { $0.control }) }
        check(visible() == Set(Toolbar.standard + [.retake, .selectArea]), "photo tools and common actions")
        for width in [360, 480, 640, 800, 1000, 1470] {
            let row = Toolbar(limit: CGFloat(width))
            for mode in [Toolbar.Mode.screen, .photo, .choosing, .cropped] {
                row.display(mode)
                let buttons = row.buttons.values.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
                check(row.bounds.width <= CGFloat(width), "fits narrow screen")
                for button in buttons {
                    check(button.image != nil && row.bounds.contains(button.frame), "photo button within row")
                }
                check(zip(buttons, buttons.dropFirst()).allSatisfy { !$0.frame.intersects($1.frame) }, "no overlap")
            }
        }
        let full = try view.result()
        check(full.width == 1920 && full.height == 1080, "original photo dimensions")
        try cache(view, name: "photo-editor")
        var observed: Command?
        view.onCommand = { command, _ in observed = command }
        func press(_ item: Control) {
            guard let button = footer.buttons[item], !button.isHidden, !footer.isHidden else {
                fatalError("Unavailable action \(item)")
            }
            button.performClick(nil)
        }
        let routes: [(Control, Command)] = [(.settings, .settings), (.retake, .retake), (.save, .save), (.copy, .copy)]
        for (item, command) in routes {
            press(item)
            check(observed == command, "photo button route")
        }
        func mouse(_ type: NSEvent.EventType, at p: CGPoint, flags: NSEvent.ModifierFlags = []) {
            let e = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags,
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            default: view.mouseUp(with: e)
            }
        }
        func atPixel(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x / snapshot.canvas.scale, y: y / snapshot.canvas.scale)
        }
        let from = atPixel(620, 150), to = atPixel(1580, 870)
        observed = nil
        mouse(.leftMouseDown, at: from, flags: .control)
        mouse(.leftMouseUp, at: from)
        check(view.selection == imageRect && observed == nil, "no accidental full copy for a click")
        press(.selectArea)
        check(view.selection == nil && visible() == [.wholePhoto, .settings], "arm a fresh crop")
        check((try? view.result()) == nil, "no full export while choosing a region")
        mouse(.leftMouseDown, at: from)
        mouse(.leftMouseUp, at: from)
        check(view.selection == nil, "single click keeps crop mode")
        mouse(.leftMouseDown, at: to)
        mouse(.leftMouseDragged, at: atPixel(900, 350))
        check(footer.isHidden, "hide footer during drag")
        mouse(.leftMouseUp, at: from)
        let cropped = try view.result()
        check(cropped.width == 960 && cropped.height == 720, "inner drag exports only selected photographic pixels")
        let reference = photo.cropping(to: CGRect(x: 620, y: 210, width: 960, height: 720))!
        try check(FileFormat.png.encode(cropped) == FileFormat.png.encode(reference), "exact crop in source pixels")
        check(!footer.isHidden && visible() == Set(Toolbar.standard + [.retake, .selectArea, .wholePhoto]),
              "no duplicate photo or crop controls")
        check(footer.frame.maxY < imageRect.minY, "row below cropped photo")
        view.tools.buttons[.arrow]?.performClick(nil)
        mouse(.leftMouseDown, at: atPixel(740, 412))
        mouse(.leftMouseUp, at: atPixel(1090, 620))
        check(view.drawing.marks.first?.tool == .arrow, "annotate a photo")
        let annotated = try view.result()
        check(annotated.width == 960 && annotated.height == 720, "annotations keep crop")
        try cache(view, name: "photo-crop")
        for (item, command) in routes {
            press(item)
            check(observed == command, "cropped photo action route")
        }
        press(.selectArea)
        mouse(.leftMouseDown, at: from)
        mouse(.leftMouseUp, at: to)
        let reselected = try view.result()
        try check(FileFormat.png.encode(annotated) == FileFormat.png.encode(reselected), "redrawing crop preserves marks")
        press(.wholePhoto)
        check(view.selection == imageRect && view.drawing.marks.count == 1, "restore photo without losing marks")
        try check(view.result().width == photo.width, "restore full resolution")
        mouse(.leftMouseDown, at: atPixel(460, 360))
        mouse(.leftMouseUp, at: atPixel(1240, 770))
        try check(view.result().width == 780, "drag directly inside full image")
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            characters: "a", charactersIgnoringModifiers: "a",
                                            isARepeat: false, keyCode: 0)!)
        check(view.selection == imageRect && !visible().contains(.wholePhoto), "Cmd+A restores whole image")
        observed = nil
        mouse(.leftMouseDown, at: from, flags: .control)
        mouse(.leftMouseUp, at: to)
        check(observed == nil, "Control drag leaves photo open")
        try check(view.result().width == 960, "output uses selected region only")
        press(.selectArea)
        mouse(.leftMouseDown, at: atPixel(1000, 840))
        mouse(.leftMouseUp, at: CGPoint(x: -70, y: -70))
        let clipped = try view.result()
        check(clipped.width == 1000 && clipped.height == 840, "no desktop margins in crop")
        check(footer.frame.maxY < imageRect.minY, "bottom edge crop clears the toolbar")
        view.cancelOperation(nil)
        check(observed == .close, "discard photo")
        if let screen = NSScreen.main {
            let capture = CaptureWindow(screen: screen, snapshot: Snapshot.photo(photo, fitting: screen.visibleFrame.size), photo: true)
            let session = Session(windows: [capture])
            var retakes = 0
            session.onCamera = { retakes += 1 }
            session.selectPhotoArea()
            check(capture.overlay.selection == nil, "screenshot shortcut selects a region of the photo")
            session.retake()
            check(retakes == 1, "retake opens camera")
            session.finish()
            session.retake()
            check(retakes == 1, "closed session cannot open camera")
        }
    }

    private static func preview(_ model: CameraModel, _ name: String) throws {
        let view = NSHostingView(rootView: CameraView(model: model, movie: MovieSession(microphones: { [] })))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.displayIfNeeded()
        try cache(view, name: name)
    }

    static func camera() async throws {
        check(Shortcut.camera.title == "⇧⌘8", "camera shortcut")
        check(CameraDelay.standard == 0 && CameraDelay.choices == [0, 3, 5, 10], "timer options")
        check(CameraModel(delay: -1).delay == 0, "invalid delay falls back safely")
        let frame = Sample.image(width: 1920, height: 1080)
        let secondFrame = Sample.image(width: 1280, height: 720)
        let source = FakeCamera()
        var authorization = AVAuthorizationStatus.notDetermined
        var prompts = 0
        let model = CameraModel(delay: 5, status: { authorization }, request: {
            prompts += 1
            authorization = .authorized
            return true
        }, makeStream: { _ in source })
        var output: [CGImage] = []
        model.onPhoto = { output.append($0) }
        model.open()
        check(prompts == 0 && source.starts == 0 && model.phase == .permission, "no automatic permission request")
        try preview(model, "camera-permission")
        await model.authorize()
        check(prompts == 1 && source.starts == 1 && model.phase == .starting, "permission before preview")
        check(model.countdown == nil, "no countdown before first frame")
        source.callback?(.frame(frame))
        check(model.phase == .live && model.countdown == nil, "never auto-start even with a configured delay")
        model.shutter()
        check(model.countdown == 5, "five seconds only after pressing shutter")
        try preview(model, "camera-live")
        let start = ProcessInfo.processInfo.systemUptime
        for index in 1...55 {
            try await Task.sleep(for: .milliseconds(100))
            source.callback?(.frame(index < 25 ? frame : secondFrame))
            if index == 32 { check(output.isEmpty && model.countdown != nil, "no early capture") }
            if !output.isEmpty { break }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        check(elapsed >= 4.5 && elapsed < 7, "five-second timer")
        check(output.count == 1 && output.first?.width == 1280, "shutter uses latest frame")
        check(model.image == nil && model.phase == .closed && source.stops == 1, "camera stops after photo")
        source.callback?(.frame(frame))
        check(model.image == nil && output.count == 1, "ignore stale callbacks")

        let denied = CameraModel(status: { .denied }, makeStream: { _ in source })
        denied.open()
        check(denied.phase == .denied && source.starts == 1, "denied camera access")
        let restricted = CameraModel(status: { .restricted }, makeStream: { _ in source })
        restricted.open()
        check(restricted.phase == .restricted && source.starts == 1, "restricted camera access")

        let manual = CameraModel(delay: 0, status: { .authorized }, makeStream: { _ in source })
        manual.onPhoto = { output.append($0) }
        manual.open()
        source.callback?(.frame(frame))
        check(manual.countdown == nil && manual.phase == .live, "manual capture mode")
        manual.size = .half
        manual.shutter()
        check(output.count == 2 && output.last?.width == 960 && output.last?.height == 540, "half resolution")
        let cancel = CameraModel(delay: 3, status: { .authorized }, makeStream: { _ in source })
        cancel.onPhoto = { output.append($0) }
        cancel.open()
        source.callback?(.frame(frame))
        cancel.shutter()
        check(cancel.countdown == 3, "custom delay")
        cancel.manualShutter()
        source.callback?(.frame(frame))
        check(cancel.countdown == nil && cancel.phase == .live, "cancel countdown, keep preview")
        cancel.stop()
        check(cancel.image == nil && output.count == 2, "escape discards preview")
        let retry = CameraModel(delay: 10, status: { .authorized }, makeStream: { _ in source })
        retry.onPhoto = { output.append($0) }
        retry.open()
        source.callback?(.frame(frame))
        retry.shutter()
        check(retry.countdown == 10, "ten seconds")
        source.callback?(.failed("unavailable"))
        check(retry.countdown == nil && retry.image == nil && retry.phase == .failed("unavailable"), "interruption")
        retry.open()
        source.callback?(.frame(frame))
        check(retry.countdown == nil, "reconnecting never triggers a photo")
        retry.shutter()
        retry.shutter()
        check(output.count == 3 && output.last?.width == 1920 && retry.phase == .closed, "retry and take now")

        let closeModel = CameraModel(delay: 5, status: { .authorized }, makeStream: { _ in source })
        let shutterWindow = CameraWindow(model: closeModel)
        check(shutterWindow.floating, "frontmost preview even when another app is active")
        for screen in NSScreen.screens {
            shutterWindow.position(on: screen)
            check(abs(shutterWindow.frame.midX - screen.frame.midX) <= 1 &&
                  abs(shutterWindow.frame.midY - screen.frame.midY) <= 1, "actual camera window center")
        }
        var didClose = false
        shutterWindow.onClose = { photo in didClose = true; check(photo == nil, "cancel does not produce a photo") }
        shutterWindow.showQuick()
        source.callback?(.frame(frame))
        check(shutterWindow.bubbleFrame != nil && closeModel.mode == .screen && !shutterWindow.busy,
              "quick shortcut opens only the idle bubble")
        if let display = shutterWindow.activeScreen, let box = shutterWindow.bubbleFrame {
            check(abs(box.maxX - display.visibleFrame.maxX + 16) < 1 &&
                  abs(box.minY - display.visibleFrame.minY - 20) < 1, "actual bottom right panel")
            shutterWindow.beginScreenshot()
            shutterWindow.endScreenshot()
            check(shutterWindow.bubbleFrame == box && closeModel.phase == .live && !didClose,
                  "taking a screenshot preserves the quick camera panel")
        }
        let menu = shutterWindow.bubbleSettings()
        check(menu.items.filter { $0.submenu != nil }.count == 3, "camera, microphone and monitor submenus")
        check(menu.items.last?.keyEquivalent == "," && menu.items.last?.isEnabled == true, "Kadr settings in camera circle")
        let monitors = menu.items[2].submenu!.items
        check(monitors.count == NSScreen.screens.count && monitors.filter { $0.state == .on }.count == 1,
              "gear lists the active display exactly once")
        for size in [CameraDesign.bubble, CameraDesign.compactBubble] {
            let compact = size == CameraDesign.compactBubble
            for x in [22.0, size.width - 22] {
                check(!CameraDesign.canDrag(at: CGPoint(x: x, y: size.height - 20), compact: compact),
                      "top controls do not start a drag")
            }
            check(CameraDesign.canDrag(at: CGPoint(x: size.width / 2, y: size.height - 20), compact: compact),
                  "the center handle still moves the panel")
        }
        let stops = source.stops
        let oldFrame = shutterWindow.bubbleFrame!
        shutterWindow.toggleBubbleCamera()
        source.callback?(.frame(frame))
        check(closeModel.phase == .off && closeModel.canRecord && closeModel.image == nil && source.stops == stops + 1,
              "video off releases the camera, rejects late frames and allows screen-only recording")
        check(shutterWindow.bubbleFrame?.size == CameraDesign.compactBubble &&
              shutterWindow.bubbleFrame?.origin == oldFrame.origin, "compact controls keep their position")
        shutterWindow.toggleBubbleCamera()
        source.callback?(.frame(frame))
        check(closeModel.phase == .live && closeModel.canRecord && shutterWindow.bubbleFrame == oldFrame,
              "camera toggle restores the circle")
        shutterWindow.show()
        check(shutterWindow.bubbleFrame == nil && closeModel.mode == .photo && closeModel.countdown == nil,
              "camera shortcut returns to manual preview")
        closeModel.shutter()
        check(closeModel.countdown == 5, "timer active before screenshot")
        shutterWindow.beginScreenshot()
        check(closeModel.countdown == nil && closeModel.phase == .live,
              "a timed photo cannot replace the screenshot being edited")
        shutterWindow.endScreenshot()
        check(!didClose && closeModel.phase == .live, "screenshot leaves camera session alive")
        shutterWindow.showQuick()
        shutterWindow.toggleBubbleCamera()
        let starts = source.starts
        shutterWindow.showIssue(.missingInput)
        check(closeModel.phase == .off && closeModel.canRecord && source.starts == starts,
              "a recording error must never restart an explicitly disabled camera")
        shutterWindow.show(mode: .photo)
        source.callback?(.frame(frame))
        check(closeModel.phase == .live && closeModel.mode == .photo, "explicit photo mode enables the camera again")
        closeModel.onCancel?()
        check(didClose && closeModel.phase == .closed && closeModel.countdown == nil, "window cancellation stops timer")
        source.callback?(.frame(frame))
        check(closeModel.image == nil, "a late frame cannot re-open the preview")

        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        let code = CVPixelBufferCreate(nil, 160, 100, kCVPixelFormatType_32BGRA, attrs, &buffer)
        guard code == kCVReturnSuccess, let buffer else { fatalError("synthetic camera frame") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!
        for row in 0..<100 {
            let pixels = base.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<160 { pixels[x] = x < 80 ? 0xFFFF0000 : 0xFF0000FF }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let converted = CameraStream.frame(from: buffer, context: CIContext())!
        let rep = NSBitmapImageRep(cgImage: converted)
        check(converted.width == 160 && converted.height == 100, "camera frame dimensions")
        check(rep.colorAt(x: 5, y: 15)!.redComponent > 0.9 && rep.colorAt(x: 140, y: 15)!.blueComponent > 0.9,
              "unmirrored camera frame")
    }
}
