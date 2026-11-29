import Foundation

enum SharedConfig {
    static let appGroupID = "group.com.socialdownload.shared"
    static let serverURLKey = "server_base_url"
    static let defaultServerURL = "http://192.168.1.100:8000"

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var serverBaseURL: String {
        get {
            let saved = sharedDefaults.string(forKey: serverURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (saved?.isEmpty == false) ? saved! : defaultServerURL
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            sharedDefaults.set(trimmed, forKey: serverURLKey)
        }
    }
}
