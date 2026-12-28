import AppKit
import UniformTypeIdentifiers

enum Tool {
    case select, arrow, rectangle, freehand

    static func held(for code: UInt16) -> Tool? {
        switch code {
        case 0: return .rectangle
        case 6: return .arrow
        case 12: return .freehand
        default: return nil
        }
    }
}

struct Mark {
    let tool: Tool
    var points: [CGPoint]
    let color: NSColor
    let width: CGFloat

    var hasStroke: Bool {
        points.count > 1 && (tool == .freehand || points.first != points.last)
    }

    mutating func extend(to point: CGPoint, constrained: Bool) {
        guard let start = points.first else { return }
        if tool == .freehand {
            if points.last != point { points.append(point) }
            return
        }
        points = [start, constrained ? point.snapped(from: start, square: tool == .rectangle) : point]
    }

    func draw() {
        guard hasStroke, let start = points.first, let end = points.last else { return }
        let path: NSBezierPath
        if tool == .freehand {
            path = NSBezierPath()
            path.move(to: start)
            for point in points.dropFirst() { path.line(to: point) }
        } else if tool == .rectangle {
            path = NSBezierPath(rect: CGRect(between: start, and: end))
        } else if tool == .arrow {
            let len = hypot(end.x - start.x, end.y - start.y)
            let dx = (end.x - start.x) / len, dy = (end.y - start.y) / len
            let head = min(len * 0.8, 8 + width * 3.2)
            // One silhouette avoids an outline through the center of the arrowhead.
            func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                CGPoint(x: start.x + along * dx - across * dy, y: start.y + along * dy + across * dx)
            }
            let neck = len - head * 0.82
            let half = min(width / 2, head * 0.19)
            path = NSBezierPath()
            path.move(to: point(0, half))
            path.line(to: point(neck, half))
            path.line(to: point(len - head, head * 0.43))
            path.line(to: end)
            path.line(to: point(len - head, -head * 0.43))
            path.line(to: point(neck, -half))
            path.line(to: point(0, -half))
            path.curve(to: point(0, half), controlPoint1: point(-half * 1.33, -half),
                       controlPoint2: point(-half * 1.33, half))
            path.close()
        } else { return }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        // A narrow keyline keeps lime and yellow visible on pale backgrounds.
        NSColor.black.withAlphaComponent(0.52).setStroke()
        path.lineWidth = tool == .arrow ? 1.5 : width + 1.5
        path.stroke()
        color.set()
        if tool == .arrow {
            path.fill()
        } else {
            path.lineWidth = width
            path.stroke()
        }
    }
}

struct Drawing {
    private(set) var marks: [Mark] = []
    private(set) var redoStack: [Mark] = []
    mutating func add(_ mark: Mark) {
        marks.append(mark)
        redoStack.removeAll()
    }
    mutating func undo() {
        if let m = marks.popLast() { redoStack.append(m) }
    }
    mutating func redo() {
        if let m = redoStack.popLast() { marks.append(m) }
    }
}

struct Snapshot {
    let image: CGImage
    let canvas: Canvas
    init(image: CGImage, size: CGSize) {
        self.image = image
        canvas = Canvas(size: size, pixels: CGSize(width: image.width, height: image.height))
    }

    func render(_ selection: CGRect, marks: [Mark], downscale: Bool) throws -> CGImage {
        let crop = canvas.crop(selection)
        let size = canvas.outputSize(selection, downscale: downscale)
        let failure = Failure(tr("Could not render the selection.", "Не удалось создать изображение."))
        guard !crop.isEmpty, let part = image.cropping(to: crop) else { throw failure }
        if marks.isEmpty, size == crop.size { return part }
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw failure }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(origin: .zero, size: size))
        context.scaleBy(x: size.width / selection.width, y: size.height / selection.height)
        context.translateBy(x: -selection.minX, y: -selection.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for mark in marks { mark.draw() }
        NSGraphicsContext.restoreGraphicsState()
        guard let result = context.makeImage() else { throw failure }
        return result
    }
}

enum FileFormat: String, CaseIterable {
    case png, jpg, bmp
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .bmp: return .bmp
        }
    }
    func encode(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        let failure = Failure(tr("Could not encode the image.", "Не удалось закодировать изображение."))
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw failure
        }
        let options: [CFString: Any] = self == .jpg ? [kCGImageDestinationLossyCompressionQuality: 0.95] : [:]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw failure }
        return data as Data
    }
}

enum Files {
    static func name(_ now: Date = Date(), source: CaptureSource? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: now)
        let app = source?.app.isEmpty == false ? source?.app : "Kadr"
        return [stamp, app, source?.title].compactMap { $0 }.joined(separator: " — ")
    }

    static func save(_ image: CGImage, folder: URL, format: FileFormat, base: String = name()) throws -> URL {
        let data = try format.encode(image)
        return try writeUnique(folder: folder, base: base, fileExtension: format.rawValue) { url in
            try data.write(to: url, options: .withoutOverwriting)
        }
    }

    static func saveMovie(_ source: URL, folder: URL, base: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return try writeUnique(folder: folder, base: base, fileExtension: "mp4") { destination in
            // Move the finalized MP4 without replacing an earlier recording or re-encoding it.
            try fm.moveItem(at: source, to: destination)
        }
    }

    // Only the system Save As dialog can authorize replacement. Keep the original
    // playable until the full MP4 has been committed, including on an external drive.
    static func saveMovie(_ source: URL, to destination: URL) throws -> URL {
        let fm = FileManager.default
        if source.standardizedFileURL == destination.standardizedFileURL { return destination }
        if !fm.fileExists(atPath: destination.path) {
            try fm.moveItem(at: source, to: destination)
            return destination
        }
        let info = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw Failure(tr("Choose a regular MP4 file.", "Выберите обычный файл MP4."))
        }
        let staged = destination.deletingLastPathComponent().appendingPathComponent(".Kadr-" + UUID().uuidString + ".mp4")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        _ = try fm.replaceItemAt(destination, withItemAt: staged)
        try? fm.removeItem(at: source)
        return destination
    }

    static func copyMovie(_ url: URL, to board: NSPasteboard) -> Bool {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return false }
        board.clearContents()
        return board.writeObjects([url as NSURL])
    }

    private static func writeUnique(folder: URL, base: String, fileExtension: String,
                                    write: (URL) throws -> Void) throws -> URL {
        for index in 1...999 {
            let name = index == 1 ? base : "\(base) (\(index))"
            let url = folder.appendingPathComponent(name).appendingPathExtension(fileExtension)
            do {
                try write(url)
                return url
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw Failure(tr("Could not find a free file name.", "Не удалось подобрать свободное имя файла."))
    }

    static func copy(_ image: CGImage, to board: NSPasteboard = .general) throws {
        let data = try FileFormat.png.encode(image)
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        if let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        board.clearContents()
        guard board.writeObjects([item]) else {
            throw Failure(tr("Could not copy the screenshot.", "Не удалось скопировать снимок."))
        }
    }
}

extension Snapshot {
    // Leave room around the image for the editor. The original CGImage remains intact.
    static func photo(_ image: CGImage, fitting display: CGSize) -> Snapshot {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let fit = min(1, max(1, display.width - 128) / width, max(1, display.height - 172) / height)
        return Snapshot(image: image, size: CGSize(width: width * fit, height: height * fit))
    }
}
