import Foundation

struct RecentItem: Codable {
    let url: URL
    let created: Date
    static var items: [RecentItem] {
        get {
            guard let data = Preferences.store.data(forKey: "recent"),
                  let list = try? JSONDecoder().decode([RecentItem].self, from: data) else { return [] }
            return list.filter {
                if $0.url.isFileURL { return true }
                return $0.url.host == "tmpfiles.org" && $0.url.scheme == "https" && $0.created.timeIntervalSinceNow > -3600
            }
        }
        set { Preferences.store.set(try? JSONEncoder().encode(newValue), forKey: "recent") }
    }
    static func add(_ url: URL) {
        items = [RecentItem(url: url, created: Date())] + items.filter { $0.url != url }.prefix(19)
    }
}
