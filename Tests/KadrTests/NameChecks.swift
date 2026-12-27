import AppKit

extension Checks {
    static func captureNames() {
        let chrome = CaptureSource(app: "Chrome", title: "CRM / ECdoc: orders - Google Chrome")
        let browser = CaptureSource(app: "Chrome", title: "Calendar")
        let mail = CaptureSource(app: "Mail")
        let stamp = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25,
                                                               hour: 10, minute: 5, second: 6))!
        let name = Files.name(stamp, source: chrome)
        check(name == "2026-12-25 10.05.06 — Chrome — CRM ECdoc orders", "sortable timestamp with clean Chrome title")
        check(Files.name(stamp, source: mail) < Files.name(stamp.addingTimeInterval(1), source: chrome), "sort by time, not app")
        check(Files.name(stamp).hasSuffix(" — Kadr"), "fallback when there is no foreground app")
        check(CaptureSource(app: "Chrome", title: "https://example.test/abc").title == nil, "avoid raw URLs")
        check(CaptureSource(app: "Chrome", title: "Инкогнито").title == nil, "omit private window marker")
        let long = CaptureSource(app: String(repeating: "Я", count: 100), title: String(repeating: "🟠", count: 500))
        check(Files.name(stamp, source: long).utf8.count < 240, "leave bytes for suffix and extension")
        var activity = RecordingUsage()
        activity.sample(chrome, at: 0)
        activity.sample(browser, at: 7)
        activity.sample(nil, at: 11)
        activity.sample(mail, at: 500)
        activity.sample(nil, at: 510)
        check(activity.main == chrome, "sum time across tabs and choose longest tab, skipping pause")
        activity.sample(mail, at: 600)
        activity.sample(nil, at: 610)
        check(activity.main == mail, "most-used app wins, not last tab")
        let savedImage = Preferences.store.object(forKey: "folder")
        let savedMovie = Preferences.store.object(forKey: "movieFolder")
        defer {
            Preferences.store.set(savedImage, forKey: "folder")
            Preferences.store.set(savedMovie, forKey: "movieFolder")
        }
        Preferences.store.removeObject(forKey: "movieFolder")
        check(Preferences.movieFolder.deletingLastPathComponent().standardizedFileURL == URL.moviesDirectory.standardizedFileURL
              && Preferences.movieFolder.lastPathComponent == "Ролики", "video folder independent of screenshots")
        let session = MovieSession(microphones: { [] })
        let dir = FileManager.default.temporaryDirectory
        let photo = dir.appendingPathComponent("Kadr Photos", isDirectory: true)
        let video = dir.appendingPathComponent("Kadr Movies", isDirectory: true)
        Preferences.folder = photo
        Preferences.movieFolder = video
        check(Preferences.folder.standardizedFileURL.path == photo.standardizedFileURL.path, "independent photo folder")
        check(session.movieFolder.standardizedFileURL.path == video.standardizedFileURL.path, "current video uses updated preference")
    }
}
