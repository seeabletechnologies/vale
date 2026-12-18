import Foundation

// Continue Watching for the Home Screen. Vale writes it and the Top Shelf extension reads it.
struct TVShelf: Codable, Equatable {
    struct Item: Codable, Equatable {
        var id: String
        var title: String
        var art: String
        var progress: Double
    }
    static let scheme = "valetv"
    static let key = "ValeTV.Shelf.1"
    var profile = ""
    var heading = ""
    var items: [Item] = []

    func link(_ item: Item) -> URL? {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "resume"
        parts.queryItems = [.init(name: "profile", value: profile), .init(name: "id", value: item.id)]
        return parts.url
    }
    // Any app can open this address, so it only names a title. Vale looks it up in the profile's own history.
    static func target(_ url: URL) -> (profile: String, id: String)? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == scheme, parts.host == "resume",
            let profile = parts.queryItems?.first(where: { $0.name == "profile" })?.value, !profile.isEmpty,
            let id = parts.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty
        else { return nil }
        return (profile, id)
    }
    func sameTiles(as other: TVShelf) -> Bool {
        profile == other.profile && heading == other.heading && items.map(\.id) == other.items.map(\.id)
    }
}

// An app and its extension can only share storage through an App Group.
enum TVShelfStore {
    static let defaults: UserDefaults? = {
        let declared = Bundle.main.object(forInfoDictionaryKey: "ValeGroup") as? String ?? ""
        let names = [declared] + signed().sorted { a, b in
            a.hasPrefix(declared) == b.hasPrefix(declared) ? a < b : a.hasPrefix(declared)
        }
        let usable = names.first {
            !$0.isEmpty && FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
        }
        return usable.flatMap(UserDefaults.init(suiteName:))
    }()
    // Some signing tools rename the group. The provisioning profile lists the name they used.
    private static func signed() -> [String] {
        guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: file), let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return [] }
        return groups(data[start.lowerBound..<end.upperBound])
    }
    static func groups(_ plist: Data) -> [String] {
        let root = try? PropertyListSerialization.propertyList(from: Data(plist), format: nil) as? [String: Any]
        let rights = root?["Entitlements"] as? [String: Any]
        return rights?["com.apple.security.application-groups"] as? [String] ?? []
    }
    static func read(_ store: UserDefaults? = defaults) -> TVShelf? {
        store?.data(forKey: TVShelf.key).flatMap { try? JSONDecoder().decode(TVShelf.self, from: $0) }
    }
    static func write(_ shelf: TVShelf, _ store: UserDefaults? = defaults) {
        guard let store, let data = try? JSONEncoder().encode(shelf) else { return }
        store.set(data, forKey: TVShelf.key)
    }
}
