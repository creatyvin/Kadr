import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable, Codable {
    static let primary = Shortcut(code: 25, flags: [.command, .shift])
    static let camera = Shortcut(code: 28, flags: [.command, .shift])
    static let quickMovie = Shortcut(code: 26, flags: [.command, .shift])
    private static let labels: [UInt16: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V", 11:"B",
        12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T", 18:"1", 19:"2", 20:"3", 21:"4",
        22:"6", 23:"5", 24:"=", 25:"9", 26:"7", 27:"-", 28:"8", 29:"0", 30:"]", 31:"O",
        32:"U", 33:"[", 34:"I", 35:"P", 37:"L", 38:"J", 39:"'", 40:"K", 41:";", 42:"\\",
        43:",", 44:"/", 45:"N", 46:"M", 47:".", 49:"Space", 50:"`", 122:"F1", 120:"F2",
        99:"F3", 118:"F4", 96:"F5", 97:"F6", 98:"F7", 100:"F8", 101:"F9", 109:"F10",
        103:"F11", 111:"F12", 105:"F13", 107:"F14", 113:"F15", 106:"F16"
    ]
    let code: UInt16
    let mask: UInt
    var flags: NSEvent.ModifierFlags { .init(rawValue: mask) }

    init(code: UInt16, flags: NSEvent.ModifierFlags) {
        self.code = code
        mask = flags.intersection([.control, .option, .shift, .command]).rawValue
    }

    var valid: Bool {
        guard let label = Self.labels[code] else { return false }
        let function = label.hasPrefix("F") && label.count > 1
        return function || !flags.intersection([.control, .option, .command]).isEmpty
    }

    func matches(_ event: NSEvent) -> Bool {
        event.type == .keyDown && self == Shortcut(code: event.keyCode, flags: event.modifierFlags)
    }
    var title: String {
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + (Self.labels[code] ?? "?")
    }
    var carbon: UInt32 {
        var result = 0
        if flags.contains(.command) { result |= cmdKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }
    static var quickPreferred: Shortcut {
        get {
            guard let data = Preferences.store.data(forKey: "quickMovieShortcut"),
                  let item = try? JSONDecoder().decode(Self.self, from: data), item.valid else { return .quickMovie }
            return item
        }
        set { Preferences.store.set(try? JSONEncoder().encode(newValue), forKey: "quickMovieShortcut") }
    }
    static var cameraPreferred: Shortcut {
        get {
            guard let data = Preferences.store.data(forKey: "cameraShortcut"),
                  let item = try? JSONDecoder().decode(Self.self, from: data), item.valid else { return .camera }
            return item
        }
        set { Preferences.store.set(try? JSONEncoder().encode(newValue), forKey: "cameraShortcut") }
    }
    static var preferred: Shortcut {
        get {
            guard let data = Preferences.store.data(forKey: "shortcut"),
                  let item = try? JSONDecoder().decode(Self.self, from: data), item.valid else { return .primary }
            return item
        }
        set { Preferences.store.set(try? JSONEncoder().encode(newValue), forKey: "shortcut") }
    }
}

final class HotKey {
    enum Mode: UInt32 {
        case screen = 0x4B414452
        case camera = 0x4B43414D
        case quickMovie = 0x4B564944
    }

    private let mode: Mode
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var current: Shortcut?
    var pressed: (() -> Void)?

    init(_ mode: Mode = .screen) {
        self.mode = mode
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            let owner = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            guard status == noErr, key.signature == owner.mode.rawValue else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { owner.pressed?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil, shortcut.valid else { return false }
        if current == shortcut { return true }
        var candidate: EventHotKeyRef?
        let id = EventHotKeyID(signature: mode.rawValue, id: UInt32(shortcut.code) | (shortcut.carbon << 8))
        guard RegisterEventHotKey(UInt32(shortcut.code), shortcut.carbon, id, GetApplicationEventTarget(),
                                  UInt32(kEventHotKeyExclusive), &candidate) == noErr else { return false }
        if let reference { UnregisterEventHotKey(reference) }
        reference = candidate
        current = shortcut
        return true
    }

    func activatePreferred() {
        let options: [Shortcut]
        switch mode {
        case .camera: options = [.cameraPreferred, .camera, Shortcut(code: 28, flags: [.option, .shift, .command])]
        case .quickMovie: options = [.quickPreferred, .quickMovie, Shortcut(code: 26, flags: [.option, .shift, .command])]
        case .screen: options = [.preferred, .primary, Shortcut(code: 25, flags: [.option, .shift, .command])]
        }
        for shortcut in options {
            if register(shortcut) { return }
        }
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        current = nil
    }

    func reconnect() {
        unregister()
        activatePreferred()
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
