#if DEBUG
import ClerkKit
import SwiftUI

/// `-screenshot-first-run <screen>`: one first-run screen with fixture data, no network and no
/// sign-in. Screens: `sign-in`, `sign-in-zine`, `email`, `email-code`, `welcome-opened`,
/// `welcome-failed`, `welcome-none`, `welcome-follow`, `welcome-follow-done`, `welcome-save`.
struct ScreenshotFirstRunView: View {
    static var screen: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-screenshot-first-run") else { return nil }
        return arguments.indices.contains(index + 1) ? arguments[index + 1] : "sign-in-zine"
    }

    let screen: String

    private static let zine = NextFirstRunZine(
        title: "Things worth your evening", author: "Erik", picks: 9,
        mix: NextFirstRunZine.mix(types: ["video", "video", "video", "video", "podcast_episode",
                                         "podcast_episode", "podcast_episode", "article", "article"]),
        pictures: [],
        lead: .init(title: "Why every bridge sings at a different pitch", note: "The one that got me hooked", picture: nil))

    private static func source(_ name: String, _ platform: String) -> NextFollowedSource {
        NextFollowedSource(
            subscriptionId: UUID().uuidString, sourceId: name, name: name, url: "https://example.com",
            platform: platform, createdAt: "2026-12-15T00:00:00Z", lastSuccessAt: nil, lastErrorCode: nil,
            waiting: 0)
    }

    private static var podcasts: [NextFollowedSource] {
        ["Hard Fork", "The Rest Is History", "Dithering"].map { source($0, "rss") }
            + (1...35).map { source("Show \($0)", "rss") }
    }

    var body: some View {
        switch screen {
        case "sign-in":
            FirstRunSignInLayout(zine: nil, arrivedFromZine: false) { buttons }
                .preferredColorScheme(.dark)
        case "email":
            ZineEmailAuthFlowView(zine: Self.zine, step: .enterEmail, emailAddress: "sam@hey.com")
                .environment(Clerk.shared)
        case "email-code":
            ZineEmailAuthFlowView(zine: Self.zine, step: .emailCode, emailAddress: "sam@hey.com", code: "481")
                .environment(Clerk.shared)
        case "welcome-opened":
            NextWelcomeView(fixtureStep: .zine, zineState: .opened(Self.zine), sources: [])
        case "welcome-failed":
            NextWelcomeView(fixtureStep: .zine, zineState: .failed, sources: [])
        case "welcome-none":
            NextWelcomeView(fixtureStep: .zine, zineState: .none, sources: [])
        case "welcome-follow":
            NextWelcomeView(fixtureStep: .follow, zineState: .opened(Self.zine), sources: [])
        case "welcome-follow-done":
            NextWelcomeView(fixtureStep: .follow, zineState: .opened(Self.zine), sources: Self.podcasts)
        case "welcome-save":
            NextWelcomeView(fixtureStep: .save, zineState: .opened(Self.zine), sources: Self.podcasts)
        default:
            FirstRunSignInLayout(zine: Self.zine, arrivedFromZine: true) { buttons }
                .preferredColorScheme(.dark)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            FirstRunAppleLabel().frame(height: 54).clipShape(.capsule)
            HStack(spacing: 10) {
                Button {} label: {
                    HStack(spacing: 10) {
                        Image("GoogleG").resizable().scaledToFit().frame(width: 18, height: 18)
                        Text("Google")
                    }
                }
                .buttonStyle(FirstRunPillStyle(kind: .secondary))
                Button {} label: { Label("Email", systemImage: "envelope") }
                    .buttonStyle(FirstRunPillStyle(kind: .secondary))
            }
        }
    }
}
#endif
