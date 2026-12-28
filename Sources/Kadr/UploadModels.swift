import AVFoundation
import Foundation

enum MovieSource: String, Codable, CaseIterable {
    case kadr = "Kadr", zoom = "Zoom"
}

enum Visibility: String, Codable, CaseIterable {
    case privateOnly = "private", unlisted, everyone = "public"

    var title: String {
        switch self {
        case .privateOnly: return tr("Private", "Ограниченный доступ")
        case .unlisted: return tr("Unlisted", "По ссылке")
        case .everyone: return tr("Public", "Открытый доступ")
        }
    }

    var explanation: String {
        switch self {
        case .privateOnly: return tr("Only you and invited viewers can watch, even with the link.",
                                     "Даже со ссылкой видео откроется только вам и приглашённым.")
        case .unlisted: return tr("Anyone with the link can watch and share it.",
                                  "Любой, у кого есть ссылка, сможет посмотреть видео и переслать её.")
        case .everyone: return tr("Anyone can find and watch this video.", "Любой сможет найти и посмотреть видео.")
        }
    }
}

struct UploadOptions: Codable, Equatable, Identifiable {
    let source: MovieSource
    var channelID: String
    var title: String
    var description = ""
    var visibility = Visibility.privateOnly
    var id: String { source.rawValue }

    var valid: Bool {
        !channelID.isEmpty && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        title.count <= 100 && description.utf8.count <= 5000 &&
        !(title + description).contains(where: { $0 == "<" || $0 == ">" })
    }

    func dated(_ date: Date) -> UploadOptions {
        var copy = self
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        copy.title += " · " + formatter.string(from: date)
        return copy
    }
}

struct MovieFile: Codable, Hashable {
    let url: URL
    let size: Int64
    let modified: Date
    let created: Date
    let inode: UInt64

    init(_ url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "mp4" else { throw Self.changed }
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let bytes = (info[.size] as? NSNumber)?.int64Value, bytes > 0,
              let date = info[.modificationDate] as? Date,
              let inode = (info[.systemFileNumber] as? NSNumber)?.uint64Value else { throw Self.changed }
        // Finder and directory enumeration may use /var and /private/var
        // respectively for the same recording. Store the canonical path.
        self.url = url.resolvingSymlinksInPath()
        self.inode = inode
        size = bytes
        modified = date
        created = info[.creationDate] as? Date ?? date
    }

    static var changed: Failure {
        Failure(tr("The MP4 is missing or changed. Select the finished recording again.",
                   "MP4 отсутствует или изменился. Выберите готовую запись заново."))
    }

    func verify() throws {
        guard (try? MovieFile(url)) == self else { throw Self.changed }
    }

    func playable() async -> Bool {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            guard duration.seconds.isFinite, duration.seconds > 0,
                  try await asset.load(.isPlayable), try await !asset.loadTracks(withMediaType: .video).isEmpty else { return false }
            try verify()
            return true
        } catch { return false }
    }
}

struct UploadJob: Codable, Identifiable {
    let id: UUID
    let file: MovieFile
    var options: UploadOptions
    var automatic: Bool
    var state: State
    var session: URL?
    var link: URL?
    var error: String?
    var updated = Date()
    enum State: String, Codable { case ready, queued, failed, finished, dismissed }
}

struct UploadRule: Codable {
    var options: UploadOptions
    var enabledSince: Date?
}

struct UploadLibrary: Codable {
    var kadr = UploadRule(options: UploadOptions(source: .kadr, channelID: "", title: "Kadr"))
    var zoom = UploadRule(options: UploadOptions(source: .zoom, channelID: "", title: "Zoom"))
    var folder: URL?
    var watchingSince: Date?
    var jobs: [UploadJob] = []

    subscript(source: MovieSource) -> UploadRule {
        get { source == .kadr ? kadr : zoom }
        set { if source == .kadr { kadr = newValue } else { zoom = newValue } }
    }

    static var location: URL {
        URL.applicationSupportDirectory.appendingPathComponent(Preferences.identifier).appendingPathComponent("YouTube.json")
    }

    func save(to url: URL) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

// Zoom creates one directory per meeting. Only scan that level and the selected
// folder. Ignore links, historical movies, unrelated MP4s and incomplete conversions.
struct ZoomScan {
    private var candidates: [MovieFile: Date] = [:]

    static func matches(_ name: String) -> Bool {
        name.lowercased().range(of: #"^(video_?[0-9]+|zoom(_?[0-9]+)?)\.mp4$"#, options: .regularExpression) != nil
    }

    mutating func scan(folder: URL, since: Date, known: Set<MovieFile>, now: Date = Date()) async throws -> [MovieFile] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        func children(_ dir: URL) throws -> [URL] {
            try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        }
        var files: [URL] = []
        for url in try children(folder) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                if values.isPackage != true { files += (try? children(url)) ?? [] }
            } else { files.append(url) }
        }
        var next = [MovieFile: Date]()
        var ready: [MovieFile] = []
        for url in files where Self.matches(url.lastPathComponent) {
            try Task.checkCancellation()
            guard let file = try? MovieFile(url), file.created >= since, file.modified >= since, !known.contains(file),
                  url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else { continue }
            let start = candidates[file] ?? now
            next[file] = start
            if now.timeIntervalSince(start) >= 10, now.timeIntervalSince(file.modified) >= 10,
               await file.playable() {
                ready.append(file)
            }
        }
        candidates = next
        return ready.sorted { $0.created < $1.created }
    }
}
