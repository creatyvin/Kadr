import AppKit

func tr(_ english: String, _ russian: String) -> String {
    let language = UserDefaults.standard.string(forKey: "language") ?? Locale.preferredLanguages.first ?? "en"
    return language.hasPrefix("ru") ? russian : english
}

enum Preferences {
    // Keep independently signed preview builds out of the installed app's upload queue and Keychain.
    static let identifier = Bundle.main.bundleIdentifier ?? "com.creatyvin.Kadr"
    static let store = UserDefaults.standard
    static var downscale: Bool { store.bool(forKey: "downscale") }
    static var folder: URL {
        get { store.url(forKey: "folder") ?? URL.desktopDirectory }
        set { store.set(newValue, forKey: "folder") }
    }
    static let defaultMovieFolder = URL.moviesDirectory.appendingPathComponent("Ролики", isDirectory: true)
    static var movieFolder: URL {
        get { store.url(forKey: "movieFolder") ?? defaultMovieFolder }
        set { store.set(newValue, forKey: "movieFolder") }
    }
    static var format: FileFormat {
        get { FileFormat(rawValue: store.string(forKey: "format") ?? "") ?? .png }
        set { store.set(newValue.rawValue, forKey: "format") }
    }
}

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
