import Foundation

extension NextAPIClient {
    /// `DELETE /v1/account/data`: erases everything this account owns on the new API (saves,
    /// zines, circle, connections, activity). Needs an interactive sign-in, which the app's
    /// Clerk session is. apps/api/docs/usage.md, "Account erasure and in-flight work".
    func eraseAccountData() async throws {
        try await change("DELETE", "/v1/account/data")
    }
}
