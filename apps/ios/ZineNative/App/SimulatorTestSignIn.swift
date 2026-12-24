#if DEBUG && targetEnvironment(simulator)
import ClerkKit
import Foundation

/// Signs a Debug build in a simulator in to the shared test account, with no typing.
/// `scripts/sim-sign-in` starts the app with the account's address in its environment and reads the
/// outcome back from a file. The address is a Clerk test address (`+clerk_test`): Clerk emails
/// nothing to it and always accepts the same code, while its test mode is on.
/// TestFlight, App Store and iPhone builds never contain this.
@MainActor
enum SimulatorTestSignIn {
    private static let code = "424242"

    private struct Failure: Error { let reason: String }

    static func runIfRequested(_ clerk: Clerk) async {
        let environment = ProcessInfo.processInfo.environment
        guard let email = environment["ZINE_TEST_EMAIL"], email.contains("+clerk_test@") else { return }
        do {
            try await signIn(clerk, email: email)
            report("ok")
        } catch let error as Failure {
            report("failed: \(error.reason)")
        } catch let error as ClerkAPIError {
            report("failed: Clerk answered \(error.code)")
        } catch {
            report("failed: \((error as NSError).domain) \((error as NSError).code)")
        }
    }

    private static func signIn(_ clerk: Clerk, email: String) async throws {
        for _ in 0..<120 where !clerk.isLoaded { try await Task.sleep(for: .milliseconds(250)) }
        guard clerk.isLoaded else { throw Failure(reason: "Clerk did not load") }

        if let user = clerk.user {
            // A saved session can have ended on the server, so ask for a token before trusting it.
            if user.primaryEmailAddress?.emailAddress.lowercased() == email.lowercased(),
               (try? await clerk.auth.getToken()) != nil {
                return
            }
            try await clerk.auth.signOut()
        }

        let sessionID: String
        do {
            let attempt = try await clerk.auth.signInWithEmailCode(emailAddress: email).verifyCode(code)
            guard attempt.status == .complete, let id = attempt.createdSessionId else {
                throw Failure(reason: "Clerk asked for more at sign-in: \(attempt.status.rawValue)")
            }
            sessionID = id
        } catch let error as ClerkAPIError where error.code == "form_identifier_not_found" {
            sessionID = try await createAccount(clerk, email: email)
        }
        try await clerk.auth.setActive(sessionId: sessionID)
        guard try await clerk.auth.getToken() != nil else { throw Failure(reason: "no session token") }
    }

    /// Zine asks for a password at sign-up. This account signs in by code, so nobody keeps it.
    private static func createAccount(_ clerk: Clerk, email: String) async throws -> String {
        let password = UUID().uuidString + UUID().uuidString.lowercased()
        let attempt = try await clerk.auth.signUp(
            emailAddress: email, password: password, legalAccepted: nil
        ).sendEmailCode().verifyEmailCode(code)
        guard attempt.status == .complete, let id = attempt.createdSessionId else {
            throw Failure(reason: "Clerk asked for more at sign-up")
        }
        return id
    }

    /// Only the outcome, never the address.
    private static func report(_ outcome: String) {
        let file = FileManager.default.temporaryDirectory.appending(path: "sim-sign-in.txt")
        try? Data(outcome.utf8).write(to: file, options: .atomic)
    }
}
#endif
