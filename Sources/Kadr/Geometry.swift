import CoreGraphics
import Foundation

extension CGPoint {
    func clamped(to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(x, rect.minX), rect.maxX), y: min(max(y, rect.minY), rect.maxY))
    }

    func snapped(from origin: CGPoint, square: Bool) -> CGPoint {
        let dx = x - origin.x, dy = y - origin.y
        if square {
            let side = min(abs(dx), abs(dy))
            return CGPoint(x: origin.x + (dx < 0 ? -side : side), y: origin.y + (dy < 0 ? -side : side))
        }
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(dx, dy)
        return CGPoint(x: origin.x + length * cos(angle), y: origin.y + length * sin(angle))
    }
}

extension CGRect {
    init(between start: CGPoint, and end: CGPoint) {
        self.init(x: min(start.x, end.x), y: min(start.y, end.y),
                  width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    func moved(dx: CGFloat, dy: CGFloat, in bounds: CGRect) -> CGRect {
        offsetBy(dx: max(bounds.minX - minX, min(dx, bounds.maxX - maxX)),
                 dy: max(bounds.minY - minY, min(dy, bounds.maxY - maxY)))
    }

    // Round edges independently so a Retina crop always covers exactly the indicated pixels.
    func aligned(scale: CGFloat) -> CGRect {
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        return CGRect(x: snap(minX), y: snap(minY), width: snap(maxX) - snap(minX), height: snap(maxY) - snap(minY))
    }
}

enum Handle: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight, left, right, top, bottom
    var x: Int {
        switch self {
        case .left, .topLeft, .bottomLeft: return -1
        case .right, .topRight, .bottomRight: return 1
        default: return 0
        }
    }
    var y: Int {
        switch self {
        case .bottom, .bottomLeft, .bottomRight: return -1
        case .top, .topLeft, .topRight: return 1
        default: return 0
        }
    }
    func center(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX + CGFloat(x) * rect.width / 2, y: rect.midY + CGFloat(y) * rect.height / 2)
    }
    static func hit(_ p: CGPoint, in rect: CGRect) -> Handle? {
        guard rect.insetBy(dx: -6, dy: -6).contains(p) else { return nil }
        let candidates = allCases.filter {
            let c = $0.center(in: rect)
            return (abs(c.x - p.x) <= 6 && abs(c.y - p.y) <= 6)
                || ($0.x == 0 && abs(c.y - p.y) <= 3)
                || ($0.y == 0 && abs(c.x - p.x) <= 3)
        }
        return candidates.min { a, b in
            let ca = a.center(in: rect), cb = b.center(in: rect)
            return hypot(ca.x - p.x, ca.y - p.y) < hypot(cb.x - p.x, cb.y - p.y)
        }
    }
    func resize(_ rect: CGRect, to p: CGPoint) -> CGRect {
        let a = CGPoint(x: x == -1 ? rect.maxX : rect.minX, y: y == -1 ? rect.maxY : rect.minY)
        let b = CGPoint(x: x == 0 ? rect.maxX : p.x, y: y == 0 ? rect.maxY : p.y)
        return CGRect(between: a, and: b)
    }
}

// AppKit has a bottom-left origin. CGImage cropping uses a top-left origin.
struct Canvas {
    let size: CGSize
    let pixels: CGSize
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var scale: CGFloat { pixels.width / size.width }

    func crop(_ rect: CGRect) -> CGRect {
        let r = rect.intersection(bounds)
        guard !r.isEmpty else { return .zero }
        let sy = pixels.height / size.height
        return CGRect(between: CGPoint(x: (r.minX * scale).rounded(), y: ((size.height - r.maxY) * sy).rounded()),
                      and: CGPoint(x: (r.maxX * scale).rounded(), y: ((size.height - r.minY) * sy).rounded()))
    }

    func outputSize(_ rect: CGRect, downscale: Bool) -> CGSize {
        let r = crop(rect)
        guard downscale, !r.isEmpty else { return r.size }
        return CGSize(width: max(1, (r.width / scale).rounded()), height: max(1, (r.height * size.height / pixels.height).rounded()))
    }
}

// Keep the row below the selection whenever there is room.
func toolbarFrame(for selection: CGRect, bounds: CGRect, size: CGSize) -> CGRect {
    let safe = bounds.insetBy(dx: 6, dy: 6)
    let below = selection.minY - 9 - size.height
    let above = selection.maxY + 9
    let y = below >= safe.minY ? below : (above + size.height <= safe.maxY ? above : safe.minY)
    let origin = CGPoint(x: (selection.midX - size.width / 2).rounded(), y: y)
    return CGRect(origin: origin, size: size).moved(dx: 0, dy: 0, in: safe)
}
