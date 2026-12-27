import AppKit

func draw(side: Int) throws {
    let n = CGFloat(side)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    ctx.scaleBy(x: n/1024, y: n/1024)
    func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
                blue: CGFloat(rgb & 255)/255, alpha: 1)
    }
    let base = CGPath(roundedRect: CGRect(x: 96, y: 96, width: 832, height: 832), cornerWidth: 188, cornerHeight: 188, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: CGColor(gray: 0, alpha: 0.26))
    ctx.setFillColor(color(0x0F1930))
    ctx.addPath(base)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(base)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0x344263), color(0x162038), color(0x080D1C)] as CFArray, locations: [0,0.54,1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 420,y: 940), end: CGPoint(x: 600,y: 90), options: [])
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
    ctx.addPath(base)
    ctx.setLineWidth(12)
    ctx.strokePath()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.translateBy(x: 512, y: 512)
    ctx.setStrokeColor(color(0xF5F9FF))
    ctx.setLineWidth(61)
    for _ in 0..<4 {
        ctx.move(to: CGPoint(x: -98, y: 239))
        ctx.addLine(to: CGPoint(x: -173, y: 239))
        ctx.addQuadCurve(to: CGPoint(x: -239, y: 173), control: CGPoint(x: -239, y: 239))
        ctx.addLine(to: CGPoint(x: -239, y: 98))
        ctx.strokePath()
        ctx.rotate(by: .pi / 2)
    }
    ctx.setShadow(offset: .zero, blur: 56, color: color(0x00B2A8).copy(alpha: 0.54))
    ctx.setStrokeColor(color(0x4FF6D1))
    ctx.setLineWidth(70)
    ctx.move(to: CGPoint(x: -114,y: -114))
    ctx.addLine(to: CGPoint(x: 98,y: 98))
    ctx.move(to: CGPoint(x: -50,y: 108))
    ctx.addLine(to: CGPoint(x: 108,y: 108))
    ctx.addLine(to: CGPoint(x: 108,y: -50))
    ctx.strokePath()
    let data = bitmap.representation(using: .png, properties: [:])!
    for points in [16,32,128,256,512] {
        let scale = side / points
        if side == points || side == points*2 {
            let suffix = scale == 1 ? "" : "@2x"
            try data.write(to: URL(fileURLWithPath: ".build/AppIcon.iconset/icon_\(points)x\(points)\(suffix).png"))
        }
    }
}
for size in [16,32,64,128,256,512,1024] { try draw(side: size) }
