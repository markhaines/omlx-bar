import Foundation

/// Optional settings about your own network, read once at launch from
/// ~/Library/Application Support/oMLX Bar/config.json (see config.example.json). Without it, only the basics show.
struct Config: Decodable {
    struct HomeAssistant: Decodable {
        var url: URL
        /// A power sensor in watts.
        var entity: String
        /// Keychain service name holding a long-lived access token.
        var tokenService: String
    }

    /// What to call this Mac in the caller list.
    var name: String?
    /// The launchd job that runs oMLX, for the restart button.
    var launchdLabel: String?
    var homeAssistant: HomeAssistant?
    /// Client machines by IP address.
    var machines: [String: CallerLookup.Machine]?

    static let file = URL.applicationSupportDirectory.appending(path: "oMLX Bar/config.json")
    private static let loaded = Result { try load(file) }
    static let shared = (try? loaded.get()) ?? Config()
    /// Shown in the popover, so a typo does not look like missing features.
    static let error: String? = if case .failure(let e) = loaded { "config.json could not be read: \(e)" } else { nil }

    static func load(_ file: URL) throws -> Config {
        guard FileManager.default.fileExists(atPath: file.path) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
    }
}
