import AppKit
import ScreenCaptureKit

struct CaptureIssue {
    let message: String
    let settings: KadrAccess?

    init(_ message: String, settings: KadrAccess? = nil) {
        self.message = message
        self.settings = settings
    }

    static var microphone: Self {
        Self(tr("Allow Kadr in Privacy & Security → Microphone, then select the microphone again.",
                "Разрешите Kadr доступ в разделе «Конфиденциальность и безопасность» → «Микрофон». Затем выберите микрофон ещё раз."),
             settings: .microphone)
    }

    static var missingInput: Self {
        Self(tr("The microphone is disconnected. Choose another input or turn off the microphone.",
                "Микрофон недоступен. Выберите другой микрофон или отключите звук."))
    }

    static func screenError(_ error: Error) -> Self {
        let failure = error as NSError
        if failure.domain == SCStreamErrorDomain && failure.code == SCStreamError.Code.userDeclined.rawValue {
            return Self(tr("Allow Kadr in Privacy & Security → Screen & System Audio Recording. Reopen Kadr if macOS asks.",
                           "Включите Kadr в разделе «Конфиденциальность и безопасность» → «Запись экрана и системного звука». Если macOS попросит, перезапустите Kadr."),
                        settings: .screen)
        }
        return Self(error.localizedDescription)
    }
}

extension NSScreen {
    var captureID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

@MainActor
enum Screen {
    static func index(at point: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }

    static var underPointer: NSScreen? {
        let screens = NSScreen.screens
        guard let index = index(at: NSEvent.mouseLocation, frames: screens.map(\.frame)) else { return nil }
        return screens[index]
    }

    static func snapshot(on screen: NSScreen) async throws -> Snapshot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let id = screen.captureID, let display = content.displays.first(where: { $0.displayID == id }) else {
            throw Failure(tr("Display unavailable.", "Монитор недоступен."))
        }
        // A still includes visible Kadr windows. MovieCapture excludes them separately.
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        let size = screen.frame.size
        config.width = Int((size.width * screen.backingScaleFactor).rounded())
        config.height = Int((size.height * screen.backingScaleFactor).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Snapshot(image: image, size: size)
    }
}

final class CaptureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var worksWhenModal: Bool { true }
    var overlay: Overlay { contentView as! Overlay }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .keyUp:
            (contentView as? Overlay)?.cancelShiftTap()
        default: break
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        (contentView as? Overlay)?.resetTransientKeys()
        super.resignKey()
    }

    init(screen: NSScreen, snapshot: Snapshot, photo: Bool = false) {
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isReleasedWhenClosed = false
        hasShadow = false
        acceptsMouseMovedEvents = true
        isOpaque = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        let safe = screen.safeAreaInsets
        let usable = CGRect(x: safe.left, y: safe.bottom, width: bounds.width - safe.left - safe.right,
                            height: bounds.height - safe.top - safe.bottom)
        contentView = Overlay(snapshot: snapshot, usable: usable, photoScreen: photo ? bounds : nil)
        makeFirstResponder(overlay)
    }
}
