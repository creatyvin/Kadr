import AppKit

// The cursor stays local to the test window. No events are posted to the user's desktop.
private final class PointerWindow: NSWindow {
    var pointer: CGPoint = .zero
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

extension Checks {
    static func editorKeys() throws {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
        let image = Sample.image(width: 1800, height: 1200)
        let start = CGPoint(x: 365, y: 250), end = CGPoint(x: 210, y: 152)
        let corner = CGPoint(x: 70, y: 70), opposite = CGPoint(x: 520, y: 350)
        func event(_ window: NSWindow, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [],
                   up: Bool = false, repeating: Bool = false) -> NSEvent {
            let letter = [0: "ф", 6: "я", 12: "й", 49: " ", 36: "\r"][Int(code)] ?? ""
            return NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: flags,
                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                    characters: letter, charactersIgnoringModifiers: letter,
                                    isARepeat: repeating, keyCode: code)!
        }
        func modifierEvent(_ window: NSWindow, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                            isARepeat: false, keyCode: code)!
        }
        func mouse(_ view: Overlay, _ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            let whereInWindow = view.convert(p, to: nil)
            (view.window as? PointerWindow)?.pointer = whereInWindow
            let e = NSEvent.mouseEvent(with: type, location: whereInWindow, modifierFlags: flags,
                timestamp: 0, windowNumber: view.window!.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .mouseMoved: view.mouseMoved(with: e)
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            default: view.mouseUp(with: e)
            }
        }

        for photo in [false, true] {
            let snap = photo ? Snapshot.photo(image, fitting: bounds.size) : Snapshot(image: image, size: bounds.size)
            let view = Overlay(snapshot: snap, usable: bounds, photoScreen: photo ? bounds : nil)
            let window = PointerWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            window.makeFirstResponder(view)
            var commands = [Command]()
            view.onCommand = { command, _ in commands.append(command) }
            func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], up: Bool = false, repeating: Bool = false) {
                let e = event(window, code, flags, up: up, repeating: repeating)
                if up || !window.performKeyEquivalent(with: e) { window.sendEvent(e) }
            }
            if photo {
                key(49)
                check(commands == [.copy], "Space can copy the whole photo")
                commands.removeAll()
                view.selectPhotoArea()
            }
            key(49)
            mouse(view, .leftMouseDown, corner)
            mouse(view, .leftMouseDragged, opposite)
            key(49)
            mouse(view, .leftMouseUp, opposite)
            key(49, repeating: true)
            key(49, .control)
            key(49, .shift)
            check(commands.isEmpty, "no Space shortcut without a finished selection, on repeat or with modifiers")
            let crop = view.selection
            func flags(_ code: UInt16, _ flags: NSEvent.ModifierFlags) {
                window.sendEvent(modifierEvent(window, code, flags))
            }
            flags(56, [])
            check(view.ink == .red, "releasing the launch shortcut alone does nothing")
            for next in [Ink.lime, .cyan, .yellow, .red] {
                let code: UInt16 = next == .cyan ? 60 : 56
                let before = view.ink
                flags(code, .shift)
                check(view.ink == before, "wait for Shift release")
                flags(code, [])
                check(view.ink == next && view.tools.buttons[.color]?.contentTintColor == next.color, "cycle and swatch")
            }
            flags(56, .shift)
            flags(55, [.command, .shift])
            flags(55, [.shift])
            flags(56, [])
            check(view.ink == .red, "other modifier cancels Shift tap")
            flags(56, .shift)
            view.resetTransientKeys()
            flags(56, [])
            check(view.ink == .red, "focus loss cancels Shift")
            view.tools.buttons[.arrow]?.performClick(nil)
            mouse(view, .mouseMoved, start)
            key(0)
            check(view.tools.buttons[.rectangle]?.selected == true, "held A highlights rectangle")
            mouse(view, .mouseMoved, end)
            key(0, repeating: true)
            key(49)
            check(commands.isEmpty && view.drawing.marks.isEmpty, "Space cannot export a partial shape")
            key(0, up: true)
            check(view.drawing.marks.first?.tool == .rectangle && view.drawing.marks.first?.points == [start, end],
                  "A draws from the pointer without clicking")
            check(view.tools.buttons[.arrow]?.selected == true, "restore arrow")
            key(6)
            mouse(view, .mouseMoved, start)
            key(6, up: true)
            check(view.drawing.marks.last?.tool == .arrow && view.drawing.marks.last?.points == [end, start],
                  "Z starts at the tail and ends at the tip")
            key(6, .command)
            check(view.drawing.marks.count == 1, "Cmd-Z still undoes")
            flags(56, .shift)
            key(6, [.command, .shift])
            flags(56, [])
            check(view.ink == .red, "redo does not advance color")
            flags(56, .shift)
            flags(56, [])
            check(view.ink == .lime && view.drawing.marks.allSatisfy { $0.color == Ink.red.color },
                  "rotating does not recolor existing drawings")
            check(view.drawing.marks.count == 2, "Cmd-Shift-Z still redoes")
            key(6)
            mouse(view, .mouseMoved, end)
            mouse(view, .leftMouseDown, start)
            mouse(view, .leftMouseDragged, end)
            key(6, up: true)
            mouse(view, .leftMouseUp, corner)
            check(view.drawing.marks.count == 3 && view.drawing.marks.last?.tool == .arrow
                    && view.drawing.marks.last?.points == [start, corner], "one mark for a drag even if Z is released early")
            flags(56, .shift)
            key(0, .shift)
            let edge = CGPoint(x: 71, y: 71)
            mouse(view, .leftMouseDown, edge)
            mouse(view, .leftMouseUp, start, .shift)
            key(0, up: true)
            flags(56, [])
            check(view.ink == .lime && view.drawing.marks.last?.color == Ink.lime.color, "Shift with A draws in current ink")
            let square = view.drawing.marks.last!
            check(square.tool == .rectangle && square.points == [edge, start.snapped(from: edge, square: true)]
                    && view.selection == crop, "A overrides resize handles inside the crop, Shift constrains")
            key(0)
            key(0, up: true)
            key(6)
            mouse(view, .mouseMoved, end)
            view.resetTransientKeys()
            key(6, up: true)
            check(view.drawing.marks.count == 4, "no accidental dots or stale preview after focus loss")
            let original = try FileFormat.png.encode(view.result())
            let turn = CGPoint(x: 350, y: 145)
            mouse(view, .mouseMoved, start)
            key(12)
            check(view.tools.buttons[.freehand]?.selected == true, "physical Q selects pencil")
            mouse(view, .mouseMoved, turn)
            key(12, repeating: true)
            mouse(view, .mouseMoved, end)
            mouse(view, .mouseMoved, start)
            key(12, up: true)
            let stroke = view.drawing.marks.last!
            check(stroke.tool == .freehand && stroke.points == [start, turn, end, start] &&
                  stroke.color == Ink.lime.color && view.tools.buttons[.arrow]?.selected == true,
                  "hold Q draws a closed loop in current ink and restores previous tool")
            let annotated = try FileFormat.png.encode(view.result())
            check(original != annotated, "freehand pixels exported even when endpoints coincide")
            key(6, .command)
            try check(FileFormat.png.encode(view.result()) == original, "undo whole stroke")
            key(6, [.command, .shift])
            try check(FileFormat.png.encode(view.result()) == annotated, "redo whole stroke")
            key(12)
            mouse(view, .mouseMoved, CGPoint(x: start.x + 1, y: start.y))
            key(12, up: true)
            check(view.drawing.marks.count == 5, "a Q tap leaves no mark")
            for code: UInt16 in [2, 14, 35, 7] {
                check(!view.performKeyEquivalent(with: event(window, code, .command)), "obsolete shortcut removed")
            }
            key(49)
            check(commands == [.copy] && view.selection == crop, "copy just the current region")
            key(0, .command)
            check(view.selection == snap.canvas.bounds && commands.count == 1, "Cmd-A keeps selecting all")
        }

        guard let screen = NSScreen.main else { fatalError("No desktop session") }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let window = CaptureWindow(screen: screen, snapshot: Snapshot(image: image, size: screen.frame.size))
        let session = Session(windows: [window], pasteboard: board)
        var finishes = 0
        session.onFinish = { _ in finishes += 1 }
        let view = window.overlay
        mouse(view, .leftMouseDown, corner)
        mouse(view, .leftMouseUp, opposite)
        window.sendEvent(modifierEvent(window, 56, .shift))
        window.sendEvent(modifierEvent(window, 56, []))
        check(view.ink == .lime, "Shift tap in capture window")
        window.sendEvent(event(window, 6))
        mouse(view, .leftMouseDown, start)
        mouse(view, .leftMouseUp, end)
        window.sendEvent(event(window, 6, up: true))
        check(view.drawing.marks.last?.tool == .arrow, "arrow through actual capture window")
        let expected = try FileFormat.png.encode(view.result())
        window.sendEvent(event(window, 49))
        check(finishes == 1 && board.data(forType: .png) == expected, "Space copies exact annotated pixels and closes")
        withExtendedLifetime(session) {}
    }
}
