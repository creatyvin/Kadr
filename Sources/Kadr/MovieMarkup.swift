import AppKit
import SwiftUI

/// The preview and encoder use the same immutable pixels. Coordinates are local to the display.
struct MovieInkFrame {
    let display: CGRect
    var layers: [Layer]

    struct Layer {
        let rect: CGRect
        let image: CGImage

        @MainActor static func render(_ rect: CGRect, scale: CGFloat, paint: () -> Void) -> Self? {
            let width = Int(ceil(rect.width * scale)), height = Int(ceil(rect.height * scale))
            guard width > 0, height > 0,
                  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.scaleBy(x: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height)
            ctx.translateBy(x: -rect.minX, y: -rect.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            paint()
            NSGraphicsContext.restoreGraphicsState()
            return ctx.makeImage().map { Self(rect: rect, image: $0) }
        }
    }

    struct Click {
        let point: CGPoint
        let start: TimeInterval
        static let duration = 0.46

        @MainActor func layer(at now: TimeInterval) -> Layer? {
            let t = (now - start) / Self.duration
            guard t >= 0, t < 1 else { return nil }
            let radius = 11 + 16 * (1 - (1 - t) * (1 - t))
            let alpha = min(1, (1 - t) * 1.6)
            let rect = CGRect(origin: point, size: .zero).insetBy(dx: -30, dy: -30)
            return Layer.render(rect, scale: 2) {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 30 - radius, dy: 30 - radius))
                Ink.yellow.color.withAlphaComponent(0.24 * alpha).setFill()
                ring.fill()
                NSColor.black.withAlphaComponent(0.55 * alpha).setStroke()
                ring.lineWidth = 5
                ring.stroke()
                Ink.yellow.color.withAlphaComponent(alpha).setStroke()
                ring.lineWidth = 3
                ring.stroke()
            }
        }
    }
}

struct MovieMarkupButtons: View {
    @ObservedObject var markup: MovieMarkup

    var body: some View {
        let shortcut = Preferences.store.string(forKey: "activeQuickMovieShortcut") ?? Shortcut.quickPreferred.title
        button("cursorarrow.click.2", tr("Highlight clicks", "Подсвечивать клики"), markup.showsClicks) {
            markup.showsClicks.toggle()
        }
        button("pencil", tr("Draw on screen", "Рисовать на экране") + "  " + shortcut, markup.drawing) {
            markup.toggleDrawing()
        }.disabled(!markup.recording)
    }

    private func button(_ icon: String, _ label: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? CameraDesign.mint : .white)
                .frame(width: 27, height: 28)
                .background(selected ? CameraDesign.mint.opacity(0.16) : .clear, in: Circle())
                .contentShape(Circle())
        }.help(label).accessibilityLabel(label)
            .accessibilityValue(selected ? tr("On", "Вкл.") : tr("Off", "Выкл."))
    }
}

private final class InkPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    var onBlur: (() -> Void)?
    override func resignKey() {
        super.resignKey()
        onBlur?()
    }
}

@MainActor
final class MovieMarkup: ObservableObject {
    private let store: UserDefaults
    private let publish: (MovieInkFrame?) -> Void
    private var panel: InkPanel?
    private var canvas: MovieInkView?
    private var monitor: Any?
    @Published private(set) var drawing = false
    @Published var recording = false {
        didSet {
            if !recording { endDrawing() }
            updateMonitor()
        }
    }
    @Published var showsClicks: Bool {
        didSet {
            store.set(showsClicks, forKey: "movieShowsClicks")
            updateMonitor()
        }
    }

    init(store: UserDefaults, publish: @escaping (MovieInkFrame?) -> Void) {
        self.store = store
        self.publish = publish
        showsClicks = store.object(forKey: "movieShowsClicks") as? Bool
            ?? store.object(forKey: "movieShowsCursor") as? Bool ?? true
    }

    func move(to screen: NSScreen) {
        guard canvas?.display != screen.frame else { return }
        let resume = recording
        stop()
        let panel = InkPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let canvas = MovieInkView(display: screen.frame, visible: screen.visibleFrame, publish: publish)
        canvas.onDone = { [weak self] in self?.endDrawing() }
        panel.onBlur = { [weak self] in self?.endDrawing() }
        panel.contentView = canvas
        panel.setFrame(screen.frame, display: true)
        self.canvas = canvas
        self.panel = panel
        panel.orderFrontRegardless()
        recording = resume
    }

    func toggleDrawing() {
        guard recording, let panel, let canvas else { return }
        if drawing { endDrawing(); return }
        drawing = true
        updateMonitor()
        // Keep even blank portions of the transparent panel hit-testable while drawing.
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.005)
        panel.ignoresMouseEvents = false
        canvas.editing = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(canvas)
    }

    func endDrawing() {
        guard drawing else { return }
        drawing = false
        canvas?.editing = false
        panel?.ignoresMouseEvents = true
        panel?.backgroundColor = .clear
        if panel?.isKeyWindow == true {
            panel?.orderOut(nil)
            panel?.orderFrontRegardless()
        }
        updateMonitor()
    }

    private func updateMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard showsClicks, recording, !drawing, let canvas else {
            canvas?.clearClicks()
            return
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak canvas] _ in
            guard let canvas, let window = canvas.window else { return }
            let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            if canvas.bounds.contains(point) { canvas.click(at: point) }
        }
    }

    func stop() {
        recording = false
        canvas?.shutdown()
        panel?.orderOut(nil)
        panel = nil
        canvas = nil
        publish(nil)
    }
}

final class MovieInkView: NSView {
    let display: CGRect
    var onDone: (() -> Void)?
    private let publish: (MovieInkFrame?) -> Void
    private let bar = NSView()
    private var buttons = [Control: ToolButton]()
    private var ink: Ink = .red
    private var tool: Tool = .freehand
    private var drawing = Drawing()
    private var pending: Mark?
    private var held: UInt16?
    private var shiftTap = false
    private var clicks = [MovieInkFrame.Click]()
    private var strokes: MovieInkFrame.Layer?
    private var layers = [MovieInkFrame.Layer]()
    private var timer: Timer?
    private var dirty = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var editing = false {
        didSet {
            bar.isHidden = !editing
            if !editing { finish(); shiftTap = false }
            window?.invalidateCursorRects(for: self)
        }
    }

    init(display: CGRect, visible: CGRect, publish: @escaping (MovieInkFrame?) -> Void) {
        self.display = display
        self.publish = publish
        super.init(frame: CGRect(origin: .zero, size: display.size))
        bar.frame = CGRect(x: bounds.midX - 160, y: visible.maxY - display.minY - 58, width: 320, height: 44)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 12
        bar.layer?.backgroundColor = ToolButton.base.cgColor
        bar.isHidden = true
        addSubview(bar)
        for (i, c) in [Control.arrow, .rectangle, .freehand, .color, .undo, .redo].enumerated() {
            let button = ToolButton(c)
            button.frame = CGRect(x: 6 + 37 * i, y: 5, width: 34, height: 34)
            button.onClick = { [weak self] in self?.choose($0.control) }
            buttons[c] = button
            bar.addSubview(button)
        }
        let clear = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: nil)!,
                             target: self, action: #selector(clearAll))
        clear.frame = CGRect(x: 228, y: 5, width: 34, height: 34)
        clear.contentTintColor = .white
        clear.isBordered = false
        clear.toolTip = tr("Clear drawings  ·  Delete", "Очистить рисунки  ·  Delete")
        clear.setAccessibilityLabel(clear.toolTip)
        bar.addSubview(clear)
        let done = NSButton(title: "Esc", target: self, action: #selector(doneDrawing))
        done.frame = CGRect(x: 266, y: 5, width: 48, height: 34)
        done.bezelStyle = .rounded
        done.toolTip = tr("Return to pointer", "Вернуться к указателю")
        bar.addSubview(done)
        refreshButtons()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        if editing { addCursorRect(bounds, cursor: .crosshair); addCursorRect(bar.frame, cursor: .arrow) }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        for layer in layers { ctx.draw(layer.image, in: layer.rect) }
    }

    func click(at point: CGPoint) {
        clicks.append(.init(point: point, start: now))
        render()
    }

    func clearClicks() {
        guard !clicks.isEmpty else { return }
        clicks.removeAll()
        render()
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
    }

    private func schedule() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.timer = nil; self?.render() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // Only re-rasterize strokes when edited. Click animation uses tiny independent tiles.
    private func render() {
        if dirty {
            let scale = min(2, 1920 / max(bounds.width, bounds.height))
            strokes = drawing.marks.isEmpty && pending?.hasStroke != true ? nil :
                MovieInkFrame.Layer.render(bounds, scale: scale) {
                    for mark in drawing.marks { mark.draw() }
                    pending?.draw()
                }
            dirty = false
        }
        let time = now
        clicks.removeAll { time - $0.start >= MovieInkFrame.Click.duration }
        layers = [strokes].compactMap { $0 } + clicks.compactMap { $0.layer(at: time) }
        publish(layers.isEmpty ? nil : MovieInkFrame(display: display, layers: layers))
        needsDisplay = true
        if !clicks.isEmpty { schedule() }
    }

    private func refreshButtons() {
        buttons[.arrow]?.selected = tool == .arrow
        buttons[.rectangle]?.selected = tool == .rectangle
        buttons[.freehand]?.selected = tool == .freehand
        buttons[.color]?.showInk(ink)
        buttons[.undo]?.isEnabled = !drawing.marks.isEmpty
        buttons[.redo]?.isEnabled = !drawing.redoStack.isEmpty
    }

    private func choose(_ control: Control) {
        guard pending == nil else { return }
        switch control {
        case .arrow: tool = .arrow
        case .rectangle: tool = .rectangle
        case .freehand: tool = .freehand
        case .color: ink = ink.next
        case .undo: drawing.undo(); dirty = true
        case .redo: drawing.redo(); dirty = true
        default: return
        }
        if dirty { render() }
        refreshButtons()
    }
    @objc private func doneDrawing() { onDone?() }
    @objc private func clearAll() {
        pending = nil
        held = nil
        drawing = Drawing()
        dirty = true
        render()
        refreshButtons()
    }

    private func begin(_ chosen: Tool, at point: CGPoint, key: UInt16? = nil) {
        shiftTap = false
        guard editing, pending == nil, bounds.contains(point), !bar.frame.contains(point) else { return }
        held = key
        pending = Mark(tool: chosen, points: [point], color: ink.color, width: 3)
    }
    private func extend(_ event: NSEvent) {
        guard pending != nil else { return }
        pending?.extend(to: convert(event.locationInWindow, from: nil), constrained: event.modifierFlags.contains(.shift))
        dirty = true
        schedule()
    }
    private func finish() {
        guard let pending else { return }
        if pending.hasStroke { drawing.add(pending) }
        self.pending = nil
        held = nil
        dirty = true
        render()
        refreshButtons()
    }
    override func mouseDown(with event: NSEvent) { begin(tool, at: convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { extend(event) }
    override func mouseMoved(with event: NSEvent) { if held != nil { extend(event) } }
    override func mouseUp(with event: NSEvent) { if held == nil { extend(event); finish() } }
    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        if flags.isEmpty && shiftTap && pending == nil { choose(.color) }
        shiftTap = flags == .shift && pending == nil && [56, 60].contains(event.keyCode)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard event.keyCode == 6, flags == .command || flags == [.command, .shift] else {
            return super.performKeyEquivalent(with: event)
        }
        choose(flags.contains(.shift) ? .redo : .undo)
        return true
    }
    override func keyDown(with event: NSEvent) {
        shiftTap = false
        guard !event.isARepeat, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return }
        switch event.keyCode {
        case 53: doneDrawing()
        case 51, 117: clearAll()
        default:
            if let chosen = Tool.held(for: event.keyCode), let window {
                begin(chosen, at: convert(window.mouseLocationOutsideOfEventStream, from: nil), key: event.keyCode)
            }
        }
    }
    override func keyUp(with event: NSEvent) { if held == event.keyCode { finish() } }
}
