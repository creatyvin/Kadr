import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
enum Checks {
    static var count = 0

    static func check(_ condition: @autoclosure () throws -> Bool, _ why: String, line: Int = #line) rethrows {
        if try !condition() { fatalError("Line \(line): \(why)") }
        count += 1
    }
    static func main() async throws {
        _ = NSApplication.shared
        Preferences.store.setVolatileDomain(["downscale": false, "language": "ru", "width": 3.0],
                                            forName: UserDefaults.argumentDomain)
        geometry()
        try updates()
        captureNames()
        try output()
        try editor()
        try editorKeys()
        try permissions()
        try panels()
        try lifecycle()
        try photoEditor()
        try await camera()
        try await inputs()
        try await displays()
        try await movies()
        print("PASS — \(count) checks")
    }

    static func geometry() {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let canvas = Canvas(size: bounds.size, pixels: CGSize(width: 1800, height: 1200))
        let r = CGRect(between: CGPoint(x: 300, y: 295), and: CGPoint(x: 100.5, y: 90))
        check(r.width == 199.5 && r.height == 205, "reverse drag")
        check(canvas.crop(r) == CGRect(x: 201, y: 610, width: 399, height: 410), "Retina pixel coordinates")
        check(canvas.outputSize(r, downscale: true) == CGSize(width: 200, height: 205), "downscale")
        check(canvas.crop(CGRect(x: -1, y: 596, width: 20, height: 120)) == CGRect(x: 0,y: 0,width: 38,height: 8), "clip")
        check(r.moved(dx: 800, dy: -100, in: bounds).origin == CGPoint(x: 700.5, y: 0), "move within bounds")
        for h in Handle.allCases {
            check(Handle.hit(h.center(in: r), in: r) == h, "handle hit")
            let next = h.resize(r, to: CGPoint(x: r.midX, y: r.midY))
            check(next.width == r.width / (h.x == 0 ? 1 : 2), "handle width")
            check(next.height == r.height / (h.y == 0 ? 1 : 2), "handle height")
        }
        let sq = CGPoint(x: 4, y: 7).snapped(from: .zero, square: true)
        check(sq == CGPoint(x: 4, y: 4), "square snapping")
        for x in stride(from: 0, through: 880, by: 40) {
            for y in stride(from: 0, through: 580, by: 40) {
                for size in [CGSize(width: 2, height: 2), CGSize(width: 440,height: 320), bounds.size] {
                    let r = CGRect(origin: CGPoint(x: x, y: y), size: size).intersection(bounds)
                    let row = toolbarFrame(for: r, bounds: bounds, size: CGSize(width: 286, height: 44))
                    check(bounds.contains(row), "toolbar remains on screen")
                    check(r.minY < 59 || row.maxY <= r.minY - 9, "prefer below the selection")
                }
            }
        }
        check(Shortcut.primary.title == "⇧⌘9" && Shortcut.quickMovie.title == "⇧⌘7", "default keys")
        check(!Shortcut(code: 0, flags: [.shift]).valid, "ignore typing")
        check(Shortcut(code: 122, flags: []).valid, "function shortcut")
        let local = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift, .capsLock],
                                     timestamp: 0, windowNumber: 0, context: nil, characters: "(",
                                     charactersIgnoringModifiers: "9", isARepeat: false, keyCode: 25)!
        check(Shortcut.primary.matches(local) && !Shortcut.camera.matches(local), "local screenshot hotkey")
        check(!Shortcut(code: 25, flags: [.command]).matches(local), "require exact local shortcut modifiers")
    }

    static func output() throws {
        let w = 160, h = 120
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.blue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(NSColor.green.cgColor)
        ctx.fill(CGRect(x: 0, y: 60, width: w, height: 60))
        let snapshot = Snapshot(image: ctx.makeImage()!, size: CGSize(width: 80,height: 60))
        let rect = CGRect(x: 10, y: 10, width: 60, height: 40)
        let mark = Mark(tool: .rectangle, points: [CGPoint(x: 15,y: 40),CGPoint(x: 55,y: 28)], color: .red, width: 3)
        for down in [false, true] {
            let image = try snapshot.render(rect, marks: [mark], downscale: down)
            check(image.width == (down ? 60 : 120) && image.height == (down ? 40 : 80), "output dimensions")
            let bitmap = NSBitmapImageRep(cgImage: image)
            func pixel(_ y: Int) -> NSColor { bitmap.colorAt(x: 12, y: y)!.usingColorSpace(.sRGB)! }
            check(pixel(2).greenComponent > 0.9 && pixel(image.height-3).blueComponent > 0.9, "no vertical flip")
            check(pixel(image.height/4).redComponent > 0.9, "annotation alignment")
            for format in FileFormat.allCases {
                let data = try format.encode(image)
                guard let decoded = NSBitmapImageRep(data: data) else { fatalError("decode \(format)") }
                check(decoded.pixelsWide == image.width && decoded.pixelsHigh == image.height, "decode \(format)")
            }
        }
        let top = try snapshot.render(CGRect(x: 5,y: 42,width: 20,height: 10), marks: [], downscale: false)
        check(NSBitmapImageRep(cgImage: top).colorAt(x: 1,y: 1)!.greenComponent > 0.9, "top crop")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try Files.copy(top, to: board)
        check(board.data(forType: .png) != nil && board.data(forType: .tiff) != nil, "pasteboard formats")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in FileFormat.allCases {
            let first = Files.suggestedURL(folder: folder, base: "test", fileExtension: format.rawValue)
            try Files.save(top, to: first, format: format)
            let second = Files.suggestedURL(folder: folder, base: "test", fileExtension: format.rawValue)
            check(second.lastPathComponent == "test (2)." + format.rawValue, "suggest an unused name")
            try check(NSBitmapImageRep(data: Data(contentsOf: first))?.pixelsWide == top.width, "original intact")
            try Files.save(snapshot.image, to: first, format: format)
            try check(NSBitmapImageRep(data: Data(contentsOf: first))?.pixelsWide == snapshot.image.width,
                      "replace the file explicitly chosen in the panel")
        }
    }

    static func cache(_ view: NSView, name: String) throws {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("cache") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = bitmap.representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: ".build/\(name).png"))
    }

    static func editor() throws {
        let snap = Snapshot(image: Sample.image(width: 1800, height: 1200), size: CGSize(width: 900, height: 600))
        let view = Overlay(snapshot: snap)
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        var command: Command?
        view.onCommand = { action, _ in command = action }
        func mouse(_ type: NSEvent.EventType, _ x: Int, _ y: Int, _ flags: NSEvent.ModifierFlags = []) {
            let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: x,y: y), modifierFlags: flags,
                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            default: view.mouseUp(with: e)
            }
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                             isARepeat: false, keyCode: code)!
        }
        func click(_ c: Control) {
            let button = view.tools.buttons[c]!
            button.performClick(nil)
        }
        check(!view.tools.isHidden && view.tools.buttons[.settings]?.isHidden == false, "settings before selection")
        click(.settings)
        check(command == .settings && view.selection == nil, "open settings without a selection")
        command = nil
        mouse(.leftMouseDown, 700, 500)
        mouse(.leftMouseDragged, 420, 230)
        mouse(.leftMouseUp, 150, 100)
        check(view.selection == CGRect(x: 150,y: 100,width: 550,height: 400), "mouse drag")
        let visible = view.tools.buttons.values.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
        check(!view.tools.isHidden && view.tools.frame.maxY < 100, "one toolbar below selection")
        check(visible.map { $0.control } == [.arrow, .rectangle, .freehand, .color, .undo, .redo, .settings, .save, .copy],
              "editor actions with settings")
        for button in visible { check(button.image != nil, "missing symbol") }
        check(view.tools.buttons[.undo]?.isEnabled == false, "start with undo disabled")
        click(.arrow)
        mouse(.leftMouseDown, 345, 247)
        mouse(.leftMouseDragged, 418, 288)
        mouse(.leftMouseUp, 485, 330)
        check(view.drawing.marks.first?.tool == .arrow, "arrow")
        let selected = view.selection
        click(.settings)
        check(command == .settings && view.selection == selected && view.drawing.marks.count == 1, "gear preserves markup")
        command = nil
        check(view.performKeyEquivalent(with: key(43, .command)) && command == .settings, "Cmd comma opens settings")
        command = nil
        click(.color)
        check(view.ink == .lime && view.tools.buttons[.color]?.contentTintColor == Ink.lime.color, "square advances ink")
        click(.rectangle)
        mouse(.leftMouseDown, 495, 252)
        mouse(.leftMouseUp, 675, 432)
        check(view.drawing.marks.map { $0.color } == [Ink.red.color, Ink.lime.color], "each mark keeps its color")
        try cache(view, name: "editor")
        let exported = try view.result()
        try FileFormat.png.encode(exported).write(to: URL(fileURLWithPath: ".build/result.png"))
        check(exported.width == 1100 && exported.height == 800, "export actual crop")
        view.keyDown(with: key(6,[.command]))
        check(view.drawing.marks.count == 1, "undo")
        view.keyDown(with: key(6,[.shift,.command]))
        check(view.drawing.marks.count == 2, "redo")
        click(.undo)
        check(view.drawing.marks.count == 1 && view.tools.buttons[.redo]?.isEnabled == true, "undo button")
        click(.redo)
        check(view.drawing.marks.last?.color == Ink.lime.color, "redo retains color")
        click(.rectangle)
        check(view.tools.buttons[.rectangle]?.selected == false, "second click returns to moving selection")
        click(.freehand)
        mouse(.leftMouseDown, 205, 264)
        mouse(.leftMouseDragged, 232, 302)
        mouse(.leftMouseDragged, 256, 269)
        mouse(.leftMouseUp, 304, 332)
        check(view.drawing.marks.last?.tool == .freehand && view.drawing.marks.last?.points.count == 4,
              "pencil button tracks every corner in one drag")
        click(.freehand)
        click(.save)
        check(command == .save, "save button")
        click(.copy)
        check(command == .copy, "copy button")
        mouse(.leftMouseDown, 700, 500)
        mouse(.leftMouseUp, 760, 510)
        check(view.selection?.maxX == 760 && view.selection?.maxY == 510, "resize")
        view.keyDown(with: key(0, .command))
        check(view.selection == view.bounds, "select all")
        view.keyDown(with: key(1, .command))
        check(command == .save, "save")
        view.keyDown(with: key(53))
        check(command == .close, "escape")
        view.resetSelection()
        command = nil
        mouse(.leftMouseDown, 40, 50, .command)
        mouse(.leftMouseUp, 105, 75)
        check(command == nil && !view.tools.isHidden, "Cmd held after trigger must leave the editor open")
        view.resetSelection()
        mouse(.leftMouseDown, 40, 50, .control)
        mouse(.leftMouseUp, 65, 75)
        check(command == nil, "Control drag no longer triggers an extra action")
    }

    static func lifecycle() throws {
        guard let screen = NSScreen.main else { fatalError("No desktop session") }
        let snap = Snapshot(image: Sample.image(width: 720, height: 480), size: screen.frame.size)
        weak var previous: Session?
        for _ in 0..<20 {
            autoreleasepool {
                let session = Session(images: [(screen, snap)])
                var count = 0
                session.onFinish = { _ in count += 1 }
                previous = session
                session.finish()
                session.finish()
                check(count == 1, "idempotent close")
            }
            check(previous == nil, "release capture session")
        }
        let window = CaptureWindow(screen: screen, snapshot: snap)
        check(window.frame == screen.frame, "screen frame")
        check(window.firstResponder === window.overlay, "keyboard goes to capture overlay")
        var observed: Command?
        window.overlay.onCommand = { observed = $0; _ = $1 }
        func send(_ code: UInt16, _ character: String, _ flags: NSEvent.ModifierFlags = []) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: character,
                                     charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
            if !window.performKeyEquivalent(with: e) { window.sendEvent(e) }
        }
        send(0, "ф", .command)
        check(window.overlay.selection == window.overlay.bounds, "select all with Cyrillic layout")
        send(8, "с", .command)
        check(observed == .copy, "copy with Cyrillic layout")
        send(53, "\u{1b}")
        check(observed == .close, "escape through window")
        check(window.worksWhenModal, "screenshots can be edited over modal panels")
        let stack = EditorStack()
        func push(_ window: CaptureWindow) -> Session {
            let editor = Session(windows: [window])
            editor.onFinish = { [weak editor] _ in if let editor { stack.remove(editor) } }
            stack.push(editor)
            return editor
        }
        let original = push(window)
        let selected = window.overlay.selection
        let panel = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 300, height: 240),
                             styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        stack.showSettings(panel)
        check(panel.isVisible && !window.isVisible, "gear suspends the original editor")
        let nested = push(CaptureWindow(screen: screen, snapshot: snap))
        check(stack.current === nested && stack.settings == nil && panel.isVisible, "capture above open settings")
        nested.finish()
        check(stack.current === original && stack.settings === panel && !window.isVisible,
              "return to contextual settings first")
        panel.close()
        stack.closing(panel)
        check(window.isVisible && selected != nil && window.overlay.selection == selected, "previous selection survives")
        let overToolbar = push(CaptureWindow(screen: screen, snapshot: snap))
        check(!window.isVisible, "suspend toolbar after taking still")
        overToolbar.finish()
        check(window.isVisible && window.overlay.selection == selected, "restore underlying editor on escape")
        let previousItems = RecentItem.items
        let format = Preferences.format
        let folder = Preferences.folder
        let base = original.filename
        let chosen = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + " снимок." + format.rawValue)
        defer {
            RecentItem.items = previousItems
            try? FileManager.default.removeItem(at: chosen)
        }
        var prompts = 0
        original.chooseDestination = { suggestion, type in
            prompts += 1
            check(!window.isVisible && suggestion.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                  "hide the overlay and start in the configured folder")
            check(suggestion.lastPathComponent == base + "." + format.rawValue && type == format.type,
                  "offer the screenshot name with its configured type")
            if prompts == 1 {
                let nested = push(CaptureWindow(screen: screen, snapshot: snap))
                nested.finish()
                check(!window.isVisible, "closing a nested screenshot leaves the save dialog in front")
            }
            return prompts == 1 ? nil : chosen
        }
        send(1, "s", .command)
        check(prompts == 1 && stack.current === original && window.isVisible && window.overlay.selection == selected,
              "canceling the keyboard save restores the selected screenshot")
        check(!FileManager.default.fileExists(atPath: chosen.path) && RecentItem.items.map(\.url) == previousItems.map(\.url),
              "cancel leaves disk and gallery alone")
        window.overlay.tools.buttons[.save]?.performClick(nil)
        original.chooseDestination = Files.chooseDestination
        check(prompts == 2 && RecentItem.items.first?.url == chosen && Preferences.folder == folder,
              "toolbar save uses the chosen file once without changing the configured folder")
        try check(NSBitmapImageRep(data: Data(contentsOf: chosen))?.pixelsWide == snap.image.width,
                  "the custom file contains the screenshot")
        check(stack.current == nil && !window.isVisible, "clean up all capture windows")
        _ = push(CaptureWindow(screen: screen, snapshot: snap))
        stack.finishAll()
        check(stack.current == nil, "finish all editors")
    }

    static func panels() throws {
        let welcome = Welcome(shortcut: "⇧⌘9", fallback: false, start: {}, demo: {}, camera: {}, settings: {})
        let settings = SettingsView(register: { _, _ in true }, start: {}, demo: {}, camera: {}, shortcut: "⇧⌘9", fallback: false, cameraShortcut: "⇧⌘8", cameraFallback: false, quickShortcut: "⇧⌘7", quickFallback: false,
            permissions: PermissionModel { $0 == .screen ? .unconfirmed : .allowed }, reset: { _ in }, restart: {})
        func snapshot(_ view: NSView, name: String) throws {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            window.displayIfNeeded()
            try cache(view, name: name)
        }
        try snapshot(NSHostingView(rootView: welcome), name: "welcome")
        try snapshot(NSHostingView(rootView: settings), name: "settings")
    }
}
