import AppKit

let w = 640, h = 376
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w*2, pixelsHigh: h*2, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: w, height: h)
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
NSGradient(starting: NSColor(srgbRed: 0.90, green: 0.98, blue: 0.97, alpha: 1),
           ending: NSColor(srgbRed: 0.91, green: 0.94, blue: 1, alpha: 1))!.draw(in: NSRect(x:0,y:0,width:w,height:h),angle: -55)
let dark = NSColor(srgbRed: 0.075, green: 0.122, blue: 0.21, alpha: 1)
func line(_ text: String, _ y: CGFloat, _ pt: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
    let attributes: [NSAttributedString.Key:Any] = [.font: NSFont.systemFont(ofSize: pt, weight: weight), .foregroundColor:color]
    let width = text.size(withAttributes: attributes).width
    text.draw(at: CGPoint(x:(CGFloat(w)-width)/2,y:y),withAttributes:attributes)
}
line("Kadr", 296, 36, .bold, dark)
line("Перетащите Kadr в папку «Программы»", 59, 17, .medium, dark)
line("Drag Kadr to Applications", 34, 13, .regular, dark.withAlphaComponent(0.7))
let stroke = NSBezierPath()
stroke.lineWidth = 5
stroke.lineCapStyle = .round
stroke.lineJoinStyle = .round
stroke.move(to: NSPoint(x:278,y:206))
stroke.line(to: NSPoint(x:362,y:206))
stroke.move(to: NSPoint(x:346,y:222))
stroke.line(to: NSPoint(x:362,y:206))
stroke.line(to: NSPoint(x:346,y:190))
NSColor(srgbRed: 0.0, green:0.54, blue:0.52, alpha:1).setStroke()
stroke.stroke()
ctx.flushGraphics()
try rep.representation(using: .png, properties: [:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
