import AppKit

enum Command: Equatable {
    case copy, save, close, retake, settings
}

private enum Drag {
    case select(CGPoint, restore: CGRect?)
    case move(CGPoint, CGRect)
    case resize(Handle, CGRect)
    case draw
}

final class Overlay: NSView {
    let snapshot: Snapshot
    let tools: Toolbar
    var onCommand: ((Command, Overlay) -> Void)?
    var onFocus: ((Overlay) -> Void)?
    private(set) var selection: CGRect? { didSet { needsDisplay = true } }
    private(set) var drawing = Drawing()
    private var selectedTool = Tool.select
    private var heldTools: [Tool] = []
    private var tool: Tool { heldTools.last ?? selectedTool }
    private var keyMark: Mark?
    private var drag: Drag?
    private var pending: Mark?
    private(set) var ink = Ink.red
    private var shiftTap: UInt16?
    private var shiftDown = false
    private var hintPoint: CGPoint?
    private var usable: CGRect
    private var inProgress: Bool { drag != nil }
    private let preview: NSImage
    let isPhoto: Bool
    private var imageBounds: CGRect { snapshot.canvas.bounds }
    private var downscale: Bool { !isPhoto && Preferences.downscale }
    private var footer: CGRect?
    private var wholePhoto: Bool { isPhoto && selection == imageBounds }

    init(snapshot: Snapshot, usable: CGRect? = nil, photoScreen: CGRect? = nil) {
        isPhoto = photoScreen != nil
        self.snapshot = snapshot
        preview = NSImage(cgImage: snapshot.image, size: snapshot.canvas.size)
        let area = usable ?? snapshot.canvas.bounds
        self.usable = area
        tools = Toolbar(limit: area.width - 16)
        super.init(frame: photoScreen ?? snapshot.canvas.bounds)
        if isPhoto {
            // Keep the photo in its own coordinate system. Neither the side margins
            // nor the editor buttons can be included in the exported pixels.
            let footerHeight: CGFloat = 60
            let origin = CGPoint(x: (imageBounds.midX - area.midX).rounded(),
                                 y: (imageBounds.midY - area.midY - footerHeight / 2).rounded())
            setBoundsOrigin(origin)
            let visible = area.offsetBy(dx: origin.x, dy: origin.y)
            let split = visible.divided(atDistance: footerHeight, from: .minYEdge)
            footer = split.slice
            self.usable = split.remainder
            selection = imageBounds
        }
        addSubview(tools)
        tools.clicked = { [weak self] in self?.clicked($0.control) }
        refresh()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                           .activeAlways, .inVisibleRect, .cursorUpdate], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func selectPhotoArea() {
        guard isPhoto, !inProgress else { return }
        resetTransientKeys()
        window?.makeKey()
        window?.makeFirstResponder(self)
        selectedTool = .select
        selection = nil
        hintPoint = nil
        refresh()
        NSCursor.crosshair.set()
    }

    private func showWholePhoto() {
        selectedTool = .select
        selection = imageBounds
        refresh()
    }

    func resetSelection() {
        resetTransientKeys()
        selection = nil
        drag = nil
        pending = nil
        drawing = Drawing()
        selectedTool = .select
        refresh()
    }

    func result() throws -> CGImage {
        guard let selection else { throw Failure(tr("Select an area first.", "Сначала выделите область.")) }
        return try snapshot.render(selection, marks: drawing.marks, downscale: downscale)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPhoto {
            NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1).setFill()
            bounds.fill()
        }
        preview.draw(in: imageBounds, from: .zero, operation: .copy, fraction: 1)
        if isPhoto {
            // Keep annotations visible while the user chooses a new crop.
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: imageBounds).addClip()
            for mark in drawing.marks { mark.draw() }
            NSGraphicsContext.restoreGraphicsState()
        }
        let shade = NSBezierPath(rect: bounds)
        if let r = selection, !r.isEmpty {
            shade.appendRect(r)
            shade.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.42).setFill()
        shade.fill()
        guard let r = selection, !r.isEmpty else {
            if isPhoto, !inProgress {
                badge(tr("Drag to select part of the photo", "Обведите нужную часть фото мышью"),
                      at: CGPoint(x: imageBounds.minX, y: imageBounds.maxY + 8))
            } else if let p = hintPoint, !inProgress {
                badge(tr("Drag to capture   ·   Esc to cancel", "Выделите область   ·   Esc для выхода"),
                      at: CGPoint(x: p.x + 14, y: p.y - 36))
            }
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: r).addClip()
        if !isPhoto { for mark in drawing.marks { mark.draw() } }
        pending?.draw()
        keyMark?.draw()
        NSGraphicsContext.restoreGraphicsState()

        if wholePhoto { return }
        let border = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        NSColor.black.withAlphaComponent(0.65).setStroke()
        border.stroke()
        NSColor.white.setStroke()
        border.setLineDash([5, 3], count: 2, phase: 0)
        border.stroke()
        if !inProgress {
            for h in Handle.allCases {
                let p = h.center(in: r)
                let handle = NSBezierPath(roundedRect: NSRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7),
                                          xRadius: 2, yRadius: 2)
                NSColor.white.setFill()
                handle.fill()
                NSColor.black.withAlphaComponent(0.6).setStroke()
                handle.stroke()
            }
        }
        let size = snapshot.canvas.outputSize(r, downscale: downscale)
        if pending == nil {
            let topFree = tools.isHidden || tools.frame.minY < r.maxY || tools.frame.minY > r.maxY + 31
            let y = r.maxY + 31 < usable.maxY && topFree ? r.maxY + 6 : r.maxY - 30
            badge("\(Int(size.width)) × \(Int(size.height))", at: CGPoint(x: r.minX, y: y))
        }
    }

    private func badge(_ string: String, at p: CGPoint) {
        let label = NSAttributedString(string: string, attributes: [.font: NSFont.monospacedDigitSystemFont(
            ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
        let size = label.size()
        let box = CGRect(origin: p, size: CGSize(width: ceil(size.width) + 16, height: ceil(size.height) + 8))
            .moved(dx: 0, dy: 0, in: usable.insetBy(dx: 5, dy: 5))
        ToolButton.base.setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: box.minX + 8, y: box.minY + 4))
    }

    private func refresh() {
        needsDisplay = true
        tools.isHidden = inProgress
        guard !tools.isHidden else { return }
        if let footer {
            tools.display(selection == nil ? .choosing : (wholePhoto ? .photo : .cropped))
            tools.setFrameOrigin(CGPoint(x: (footer.midX - tools.frame.width / 2).rounded(),
                                         y: (footer.midY - tools.frame.height / 2).rounded()))
        } else if let selection {
            tools.display(.screen)
            tools.setFrameOrigin(toolbarFrame(for: selection, bounds: usable, size: tools.frame.size).origin)
        } else {
            tools.display(.waiting)
            tools.setFrameOrigin(CGPoint(x: usable.maxX - tools.frame.width - 16, y: usable.maxY - 60))
        }
        tools.buttons[.arrow]?.selected = tool == .arrow
        tools.buttons[.rectangle]?.selected = tool == .rectangle
        tools.buttons[.freehand]?.selected = tool == .freehand
        tools.buttons[.undo]?.isEnabled = !drawing.marks.isEmpty
        tools.buttons[.redo]?.isEnabled = !drawing.redoStack.isEmpty
        tools.buttons[.color]?.showInk(ink)
    }

    private func clicked(_ control: Control) {
        resetTransientKeys()
        window?.makeFirstResponder(self)
        switch control {
        case .arrow: selectedTool = selectedTool == .arrow ? .select : .arrow
        case .rectangle: selectedTool = selectedTool == .rectangle ? .select : .rectangle
        case .freehand: selectedTool = selectedTool == .freehand ? .select : .freehand
        case .undo: drawing.undo()
        case .redo: drawing.redo()
        case .color: ink = ink.next
        case .settings: send(.settings)
        case .save: send(.save)
        case .copy: send(.copy)
        case .retake: send(.retake)
        case .selectArea: selectPhotoArea()
        case .wholePhoto: showWholePhoto()
        }
        refresh()
    }

    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).clamped(to: imageBounds)
    }

    private func cursor(at p: CGPoint) -> NSCursor {
        if !tools.isHidden && tools.frame.contains(p) { return .pointingHand }
        if isPhoto && !imageBounds.insetBy(dx: -6, dy: -6).contains(p) { return .arrow }
        guard let r = selection else { return .crosshair }
        if wholePhoto && tool == .select { return .crosshair }
        if !heldTools.isEmpty && r.contains(p) { return .crosshair }
        if !wholePhoto, let h = Handle.hit(p, in: r) {
            if h.x == 0 { return .resizeUpDown }
            if h.y == 0 { return .resizeLeftRight }
            return .crosshair
        }
        if r.contains(p) {
            if tool == .select { return .openHand }
        }
        return .crosshair
    }

    override func cursorUpdate(with event: NSEvent) { cursor(at: convert(event.locationInWindow, from: nil)).set() }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let start = keyMark?.points.first, let selection {
            let end = p.clamped(to: selection)
            // Ignore jitter on a key tap, but allow a pencil stroke to return to its origin.
            let drawingLine = keyMark?.tool == .freehand && keyMark?.hasStroke == true
            if drawingLine || hypot(end.x - start.x, end.y - start.y) >= 2 {
                keyMark?.extend(to: end, constrained: event.modifierFlags.contains(.shift))
            } else {
                keyMark?.points = [start]
            }
            needsDisplay = true
        }
        if !isPhoto && selection == nil {
            // Moving the hint should not repaint the full Retina desktop every frame.
            if let hintPoint { setNeedsDisplay(hintArea(hintPoint)) }
            hintPoint = p
            setNeedsDisplay(hintArea(p))
        }
        cursor(at: p).set()
    }

    private func hintArea(_ point: CGPoint) -> CGRect {
        CGRect(x: point.x - 300, y: point.y - 85, width: 620, height: 125)
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hintPoint = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        shiftTap = nil
        // A real drag takes precedence over the key-only preview.
        keyMark = nil
        needsDisplay = true
        if isPhoto && !imageBounds.insetBy(dx: -6, dy: -6).contains(convert(event.locationInWindow, from: nil)) { return }
        let p = point(event)
        onFocus?(self)
        window?.makeKey()
        window?.makeFirstResponder(self)
        let mods = event.modifierFlags
        if wholePhoto && tool == .select {
            if event.clickCount == 2 { send(.copy); return }
            drag = .select(p, restore: imageBounds)
        } else if !wholePhoto, let r = selection, (heldTools.isEmpty || !r.contains(p)), let h = Handle.hit(p, in: r) {
            drag = .resize(h, r)
        } else if let r = selection, r.contains(p) {
            if tool == .select || mods.contains(.option) {
                if event.clickCount == 2 { send(.copy); return }
                drag = .move(p, r)
                NSCursor.closedHand.set()
            } else {
                pending = Mark(tool: tool, points: [p], color: ink.color, width: 3)
                drag = .draw
            }
        } else {
            drag = .select(p, restore: isPhoto ? selection : nil)
            selection = nil
            selectedTool = .select
            if !isPhoto { drawing = Drawing() }
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        let p = point(event)
        let shift = event.modifierFlags.contains(.shift)
        let scale = snapshot.canvas.scale
        switch drag {
        case .select(let start, _):
            selection = CGRect(between: start, and: shift ? p.snapped(from: start, square: true) : p).aligned(scale: scale)
        case .resize(let h, let rect):
            selection = h.resize(rect, to: p).aligned(scale: scale)
        case .move(let start, let rect):
            selection = rect.moved(dx: p.x - start.x, dy: p.y - start.y, in: imageBounds).aligned(scale: scale)
        case .draw:
            pending?.extend(to: p, constrained: shift)
            needsDisplay = true
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        mouseDragged(with: event)
        self.drag = nil
        if let mark = pending {
            if mark.hasStroke { drawing.add(mark) }
            pending = nil
        }
        let empty = selection.map { $0.width < 1 || $0.height < 1 } ?? true
        if empty {
            switch drag {
            case .resize(_, let old): selection = old
            case .select(_, let old): selection = old
            default: break
            }
        }
        refresh()
        cursor(at: convert(event.locationInWindow, from: nil)).set()
    }

    private func send(_ command: Command) {
        if command != .close && (inProgress || (command != .settings && selection == nil)) { return }
        onCommand?(command, self)
    }

    override func rightMouseDown(with event: NSEvent) {
        resetTransientKeys()
        if selection == nil { send(.close) }
        else { selectedTool = .select; refresh() }
    }

    // Only a new, isolated Shift tap changes ink. The screenshot shortcut can
    // release Shift here, and Shift-drag / Cmd-Shift-Z must never change ink.
    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .function, .shift])
        let wasDown = shiftDown
        shiftDown = flags.contains(.shift)
        let candidate = shiftTap
        shiftTap = nil
        guard event.keyCode == 56 || event.keyCode == 60, selection != nil,
              !inProgress, heldTools.isEmpty else { return }
        if !wasDown && flags == .shift {
            shiftTap = event.keyCode
        } else if flags.isEmpty && candidate == event.keyCode {
            ink = ink.next
            refresh()
        }
    }

    func cancelShiftTap() { shiftTap = nil }

    func resetTransientKeys() {
        shiftTap = nil
        shiftDown = false
        guard !heldTools.isEmpty else { return }
        heldTools.removeAll()
        keyMark = nil
        refresh()
    }

    private func heldTool(for code: UInt16) -> Tool? {
        switch code {
        case 0: return .rectangle
        case 6: return .arrow
        case 12: return .freehand
        default: return nil
        }
    }

    private func beginHeldTool(_ chosen: Tool) {
        guard let selection, !heldTools.contains(chosen) else { return }
        heldTools.append(chosen)
        keyMark = nil
        refresh()
        guard let window else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        cursor(at: p).set()
        if selection.contains(p), hitTest(convert(p, to: superview)) === self {
            keyMark = Mark(tool: chosen, points: [p], color: ink.color, width: 3)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let released = heldTool(for: event.keyCode), heldTools.contains(released) else {
            super.keyUp(with: event)
            return
        }
        if let mark = keyMark, mark.tool == released {
            if mark.hasStroke { drawing.add(mark) }
            keyMark = nil
        }
        heldTools.removeAll { $0 == released }
        refresh()
        if let window, !inProgress { cursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)).set() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        shiftTap = nil
        return shortcut(event) || super.performKeyEquivalent(with: event)
    }

    // Physical keys work with Cyrillic input sources.
    private func shortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        guard !inProgress, flags == .command || flags == [.shift, .command] && event.keyCode == 6 else {
            return false
        }
        switch event.keyCode {
        case 43: send(.settings)
        case 8: send(.copy)
        case 1: send(.save)
        case 0:
            resetTransientKeys()
            onFocus?(self)
            if isPhoto { showWholePhoto() }
            else { selection = imageBounds }
        case 6:
            resetTransientKeys()
            if flags.contains(.shift) { drawing.redo() } else { drawing.undo() }
        default: return false
        }
        refresh()
        return true
    }

    override func cancelOperation(_ sender: Any?) { send(.close) }

    override func keyDown(with event: NSEvent) {
        shiftTap = nil
        if event.modifierFlags.contains(.command) {
            if !shortcut(event) { super.keyDown(with: event) }
            return
        }
        if event.keyCode == 53 { send(.close); return }
        guard !inProgress, !event.isARepeat,
              event.modifierFlags.intersection([.option, .control, .function]).isEmpty else { return }
        if event.keyCode == 49, !event.modifierFlags.contains(.shift), heldTools.isEmpty {
            send(.copy)
        } else if let chosen = heldTool(for: event.keyCode) {
            beginHeldTool(chosen)
        }
    }
}
