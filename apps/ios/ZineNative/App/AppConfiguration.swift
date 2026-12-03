import Foundation

struct AppConfiguration {
    let apiBaseURL: URL
    /// The new API (`apps/api`, `/v1`). Screens rebuilt on the new backend call only this.
    var nextAPIBaseURL = URL(string: "https://api-next.myzine.app")!
    /// A token for a local `apps/api` copy, so a Debug build can read it without Clerk. Always nil
    /// in Release builds and for any address that is not this machine.
    var nextAPILocalToken: String? = nil
    let clerkPublishableKey: String
    let googleClientID: String
    let spotifyClientID: String
    let xClientID: String

    var isClerkConfigured: Bool {
        clerkPublishableKey.hasPrefix("pk_") && !clerkPublishableKey.contains("replace_me")
    }

    static let current: AppConfiguration = {
        let values = Bundle.main.infoDictionary ?? [:]
        let apiURLString = values["ZINEAPIBaseURL"] as? String ?? "https://api.myzine.app"
        let nextAPIURL = (values["ZINENextAPIBaseURL"] as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://api-next.myzine.app")!
        let key = values["ZINEClerkPublishableKey"] as? String ?? ""
        let googleClientID = values["ZINEGoogleClientID"] as? String ?? ""
        let spotifyClientID = values["ZINESpotifyClientID"] as? String ?? ""
        let xClientID = values["ZINEXClientID"] as? String ?? ""

        return AppConfiguration(
            apiBaseURL: URL(string: apiURLString) ?? URL(string: "https://api.myzine.app")!,
            nextAPIBaseURL: nextAPIURL,
            nextAPILocalToken: localToken(values["ZINENextAPILocalToken"] as? String, for: nextAPIURL),
            clerkPublishableKey: key.trimmingCharacters(in: .whitespacesAndNewlines),
            googleClientID: googleClientID.trimmingCharacters(in: .whitespacesAndNewlines),
            spotifyClientID: spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines),
            xClientID: xClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }()

    static func localToken(_ value: String?, for url: URL) -> String? {
        #if DEBUG
        let token = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let loopback = ["localhost", "127.0.0.1", "::1"].contains(url.host() ?? "")
        return loopback && url.scheme == "http" && !token.isEmpty ? token : nil
        #else
        return nil
        #endif
    }
}
