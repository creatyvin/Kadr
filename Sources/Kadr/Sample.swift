import AppKit

// The welcome illustration doubles as a safe, entirely local practice canvas.
enum Sample {
    static func image(width: Int, height: Int) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        func color(_ hex: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [color(0x4562AE), color(0xF09C94), color(0xFFCD91)] as CFArray,
                                  locations: [0, 0.6, 1])!
        c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0.25*h),
                             options: .drawsAfterEndLocation)
        let radius = min(w * 0.09, h * 0.17)
        c.setFillColor(color(0xFFF4BB))
        c.fillEllipse(in: CGRect(x: 0.65*w - radius, y: 0.57*h - radius, width: 2*radius, height: 2*radius))
        func ridge(_ hex: Int, _ heights: [Double]) {
            c.beginPath()
            c.move(to: .zero)
            for i in 0...720 {
                let t = Double(i)/720
                let pos = t * Double(heights.count - 1)
                let j = min(Int(pos), heights.count - 2)
                let y = heights[j] + (pos - Double(j)) * (heights[j+1] - heights[j])
                let detail = sin(t * 130) * 0.006 + cos(t * 269) * 0.005 + sin(t * 710) * 0.003
                c.addLine(to: CGPoint(x: t*w, y: h*(y + detail)))
            }
            c.addLine(to: CGPoint(x: w, y: 0))
            c.closePath()
            c.setFillColor(color(hex))
            c.fillPath()
        }
        ridge(0xB47786, [0.66, 0.54, 0.60, 0.48, 0.52, 0.43, 0.38, 0.47, 0.41, 0.50, 0.57, 0.49])
        ridge(0x625781, [0.42, 0.53, 0.43, 0.37, 0.44, 0.36, 0.33, 0.29, 0.36, 0.43, 0.55])
        ridge(0x343960, [0.51, 0.44, 0.33, 0.32, 0.25, 0.17, 0.24, 0.29, 0.34, 0.32, 0.44])
        ridge(0x17223F, [0.22, 0.24, 0.18, 0.11, 0.09, 0.08, 0.12, 0.20, 0.23, 0.35])
        return c.makeImage()!
    }
}
