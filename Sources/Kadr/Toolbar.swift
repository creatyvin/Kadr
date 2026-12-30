import AppKit

enum Ink: Int, CaseIterable {
    case red, lime, cyan, yellow

    var next: Ink { Self.allCases[(rawValue + 1) % Self.allCases.count] }

    var name: String {
        switch self {
        case .red: return tr("Red", "Красный")
        case .lime: return tr("Lime", "Салатовый")
        case .cyan: return tr("Cyan", "Голубой")
        case .yellow: return tr("Yellow", "Жёлтый")
        }
    }

    var color: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 1, green: 0.16, blue: 0.13, alpha: 1)
        case .lime: return NSColor(srgbRed: 0.56, green: 1, blue: 0.04, alpha: 1)
        case .cyan: return NSColor(srgbRed: 0.02, green: 0.77, blue: 1, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1, green: 0.85, blue: 0, alpha: 1)
        }
    }
}

enum Control: Hashable {
    case arrow, rectangle, freehand, color, undo, redo, save, copy
    case retake, selectArea, wholePhoto, settings

    var symbol: String {
        switch self {
        case .settings: return "gearshape"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .freehand: return "pencil"
        case .color: return "square.fill"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .save: return "square.and.arrow.down"
        case .copy: return "doc.on.doc"
        case .retake: return "arrow.clockwise"
        case .selectArea: return "rectangle.dashed"
        case .wholePhoto: return "arrow.up.left.and.arrow.down.right"
        }
    }
    var title: String {
        switch self {
        case .arrow: return tr("Arrow  ·  Hold Z", "Стрелка  ·  Удерживайте Z (Я)")
        case .rectangle: return tr("Rectangle  ·  Hold A", "Прямоугольник  ·  Удерживайте A (Ф)")
        case .freehand: return tr("Freehand  ·  Hold Q", "Свободное рисование  ·  Удерживайте Q (Й)")
        case .color: return tr("Next color  ·  Shift", "Следующий цвет  ·  Shift")
        case .undo: return tr("Undo", "Отменить действие") + "  ⌘Z"
        case .redo: return tr("Redo", "Повторить") + "  ⇧⌘Z"
        case .settings: return tr("Kadr Settings", "Настройки Kadr") + "  ⌘,"
        case .save: return tr("Save…", "Сохранить…") + "  ⌘S"
        case .copy: return tr("Copy and close  ·  Space or ⌘C", "Скопировать и закрыть  ·  Пробел или ⌘C")
        case .retake: return tr("Retake", "Переснять")
        case .selectArea: return tr("Select area", "Выделить зону")
        case .wholePhoto: return tr("Full photo", "Всё фото")
        }
    }
}

final class ToolButton: NSButton {
    static let accent = NSColor(srgbRed: 0.27, green: 0.90, blue: 0.78, alpha: 1)
    static let base = NSColor(srgbRed: 0.075, green: 0.092, blue: 0.126, alpha: 0.98)
    let control: Control
    var onClick: ((ToolButton) -> Void)?
    var selected = false { didSet { updateAppearance() } }
    private var hovered = false { didSet { updateAppearance() } }

    init(_ control: Control) {
        self.control = control
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        title = ""
        imagePosition = .imageOnly
        isBordered = false
        focusRingType = .none
        toolTip = control.title
        setAccessibilityLabel(control.title)
        let config = NSImage.SymbolConfiguration(pointSize: control == .color ? 18 : 15, weight: .semibold)
        image = NSImage(systemSymbolName: control.symbol, accessibilityDescription: control.title)?
            .withSymbolConfiguration(config)
        action = #selector(tapped)
        target = self
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    @objc private func tapped() { onClick?(self) }

    func showInk(_ ink: Ink) {
        contentTintColor = ink.color
        toolTip = ink.name + "  ·  " + control.title
        setAccessibilityValue(ink.name)
    }

    private func updateAppearance() {
        let copy = control == .copy
        if control != .color { contentTintColor = copy ? Self.base : (selected ? Self.accent : .white) }
        let fill = selected ? Self.accent.withAlphaComponent(0.18) : .clear
        let hover = hovered && isEnabled ? NSColor.white.withAlphaComponent(0.13) : fill
        layer?.backgroundColor = (copy ? Self.accent : hover).cgColor
    }
}

/// One row for both editors. Only camera-specific actions need an extra group.
final class Toolbar: NSView {
    enum Mode { case screen, photo, choosing, cropped, waiting }
    static let standard: [Control] = [.arrow, .rectangle, .freehand, .color, .undo, .redo, .settings, .save, .copy]
    private(set) var buttons: [Control: ToolButton] = [:]
    var clicked: ((ToolButton) -> Void)?
    private let limit: CGFloat
    private var mode: Mode?
    private var dividers: [CALayer] = []

    init(limit: CGFloat) {
        self.limit = limit
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = ToolButton.base.cgColor
        layer?.cornerRadius = 12
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.borderWidth = 0.75
        for control in Self.standard + [.retake, .selectArea, .wholePhoto] {
            let button = ToolButton(control)
            button.onClick = { [weak self] in self?.clicked?($0) }
            addSubview(button)
            buttons[control] = button
        }
        display(.screen)
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ mode: Mode) {
        guard mode != self.mode else { return }
        self.mode = mode
        let photo: [Control]
        switch mode {
        case .screen, .waiting: photo = []
        case .photo: photo = [.retake, .selectArea]
        case .choosing: photo = [.wholePhoto]
        case .cropped: photo = [.retake, .selectArea, .wholePhoto]
        }
        let controls = mode == .waiting ? [.settings] : mode == .choosing ? photo + [.settings] : photo + Self.standard
        for (c, button) in buttons { button.isHidden = !controls.contains(c) }
        dividers.forEach { $0.removeFromSuperlayer() }
        dividers.removeAll()
        let breaks: Set<Control> = mode == .waiting ? [] : photo.isEmpty ? [.undo, .settings] : [.arrow, .undo, .settings]
        let spacing = CGFloat(controls.filter { breaks.contains($0) }.count) * 11 + 12
        let step = min(36, floor((limit - spacing) / CGFloat(controls.count)))
        let labelWidth = photo.reduce(CGFloat.zero) { $0 + ceil(($1.title as NSString).size(withAttributes:
            [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width) + 10 }
        let labels = spacing + step * CGFloat(controls.count) + labelWidth <= limit
        var x: CGFloat = 6
        for c in controls {
            guard let button = buttons[c] else { continue }
            if breaks.contains(c) {
                let line = CALayer()
                line.backgroundColor = NSColor.white.withAlphaComponent(0.19).cgColor
                line.frame = CGRect(x: x + 5, y: 12, width: 1, height: 20)
                layer?.addSublayer(line)
                dividers.append(line)
                x += 11
            }
            var width = step
            if photo.contains(c) {
                button.imagePosition = labels ? .imageLeading : .imageOnly
                let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                           .foregroundColor: NSColor.white]
                button.attributedTitle = NSAttributedString(string: labels ? c.title : "", attributes: style)
                if labels { width += ceil(button.attributedTitle.size().width) + 10 }
            }
            button.frame = CGRect(x: x + 1, y: 6, width: width - 2, height: 32)
            x += width
        }
        setFrameSize(CGSize(width: x + 6, height: 44))
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}
