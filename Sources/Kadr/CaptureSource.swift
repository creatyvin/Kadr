import AppKit

/// Only the foreground app and an optional public Chrome window title are used.
/// No browser automation, URL requests, tab enumeration or background history.
struct CaptureSource: Equatable {
    let app: String
    let title: String?

    init(app: String, title: String? = nil) {
        self.app = Self.clean(app, limit: 64)
        self.title = title.flatMap { value in
            var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            for suffix in [" - Google Chrome", " — Google Chrome", " – Google Chrome"] where text.hasSuffix(suffix) {
                text.removeLast(suffix.count)
            }
            guard !text.contains("://"), !text.lowercased().hasPrefix("www."),
                  !text.lowercased().contains("incognito"), !text.lowercased().contains("инкогнито"),
                  text != app, text != "Google Chrome" else { return nil }
            let safe = Self.clean(text, limit: 108)
            return safe.isEmpty ? nil : safe
        }
    }

    private static func clean(_ text: String, limit: Int) -> String {
        let separators = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
            .union(.whitespacesAndNewlines).union(.illegalCharacters)
        let words = text.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
        var result = ""
        for character in words.precomposedStringWithCanonicalMapping {
            if result.utf8.count + character.utf8.count > limit { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " .-–—"))
    }

    @MainActor static func current(fallback: NSRunningApplication?, screen: NSScreen?) -> CaptureSource? {
        let own = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        let active = front?.processIdentifier == own || front?.activationPolicy != .regular ? fallback : front
        guard let active, active.processIdentifier != own, let name = active.localizedName else { return nil }
        guard active.bundleIdentifier == "com.google.Chrome" else { return CaptureSource(app: name) }
        let title = chromeTitle(pid: active.processIdentifier, screen: screen)
        return CaptureSource(app: "Chrome", title: title)
    }

    @MainActor private static func chromeTitle(pid: pid_t, screen: NSScreen?) -> String? {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return nil }
        let screenID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        for row in windows {
            guard row[kCGWindowOwnerPID as String] as? Int32 == pid, row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 160, frame.height >= 90 else { continue }
            if let screenID, !CGDisplayBounds(screenID).intersects(frame) { continue }
            return row[kCGWindowName as String] as? String
        }
        return nil
    }
}

/// Aggregate only the time spent recording. The same app may have several tab titles.
struct RecordingUsage {
    private var totals: [String: TimeInterval] = [:]
    private var tabs: [String: [String: TimeInterval]] = [:]
    private var last: (CaptureSource, TimeInterval)?

    mutating func sample(_ source: CaptureSource?, at time: TimeInterval) {
        if let (prior, start) = last {
            let duration = max(0, time - start)
            totals[prior.app, default: 0] += duration
            if let title = prior.title {
                tabs[prior.app, default: [:]][title, default: 0] += duration
            }
        }
        last = source.map { ($0, time) }
    }

    var main: CaptureSource? {
        guard let app = totals.max(by: { $0.value < $1.value })?.key else { return last?.0 }
        let title = tabs[app]?.max(by: { $0.value < $1.value })?.key
        return CaptureSource(app: app, title: title)
    }
}
