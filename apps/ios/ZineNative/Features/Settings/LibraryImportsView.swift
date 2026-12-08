import Observation
import SwiftUI

/// Connects Spotify, YouTube and X so what you save there lands in your library, dated when you
/// saved it (`/v1/imports`, apps/api/docs/imports.md).
@MainActor
@Observable
final class LibraryImportsStore {
    private(set) var states: [NextImportProvider: NextImportState] = [:]
    private(set) var busy: Set<NextImportProvider> = []
    private(set) var isLoading = false
    var error: String?

    func state(_ provider: NextImportProvider) -> NextImportState {
        states[provider] ?? .notConnected
    }

    func load(_ client: NextAPIClient, pollActive: Bool = false) async {
        isLoading = states.isEmpty
        defer { isLoading = false }
        do {
            async let connections = client.connections()
            async let imports = client.imports()
            let (c, i) = try await (connections, imports)
            for provider in NextImportProvider.allCases {
                states[provider] = NextImportState(provider: provider, connections: c, imports: i)
            }
            // Opening this page is a good moment to look for new saves.
            if pollActive {
                for provider in NextImportProvider.allCases where state(provider).isOn {
                    try? await client.syncImport(provider)
                }
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Signs in to the platform when needed, then starts the import.
    func turnOn(
        _ provider: NextImportProvider,
        client: NextAPIClient,
        signIn: (NextImportProvider) async throws -> ProviderAuthorizer.Grant
    ) async {
        busy.insert(provider)
        defer { busy.remove(provider) }
        do {
            let connections = try await client.connections()
            let connected = connections.contains {
                $0.provider == provider.connection && $0.status == "active"
            }
            if !connected || state(provider) == .needsReconnect {
                let grant = try await signIn(provider)
                try await client.connectProvider(
                    provider.connection, code: grant.code, codeVerifier: grant.codeVerifier,
                    redirectUri: grant.redirectUri, clientId: grant.clientID)
            }
            try await client.startImport(provider)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        await load(client)
    }

    func turnOff(_ provider: NextImportProvider, client: NextAPIClient) async {
        busy.insert(provider)
        defer { busy.remove(provider) }
        do {
            try await client.stopImport(provider)
        } catch let NextAPIError.service(status, _, _, _) where status == 404 {
        } catch {
            self.error = error.localizedDescription
        }
        await load(client)
    }
}

struct LibraryImportsView: View {
    let client: NextAPIClient

    @State private var store = LibraryImportsStore()
    @State private var authorizer = ProviderAuthorizer()
    @State private var confirmingOff: NextImportProvider?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Save things where you find them. They show up in your library, dated when you saved them.")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(NextImportProvider.allCases) { provider in
                    importCard(provider)
                }

                Text("Removing something on the other platform doesn’t remove it from Zine.")
                    .font(.caption)
                    .foregroundStyle(ZineTheme.tertiaryText)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(ZineTheme.canvas)
        .navigationTitle("Imports")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load(client, pollActive: true) }
        .refreshable { await store.load(client, pollActive: true) }
        .confirmationDialog(
            "Stop importing from \(confirmingOff?.title ?? "")?",
            isPresented: Binding(get: { confirmingOff != nil }, set: { if !$0 { confirmingOff = nil } }),
            titleVisibility: .visible
        ) {
            Button("Stop Importing", role: .destructive) {
                guard let provider = confirmingOff else { return }
                ActionRowHaptics.play()
                Task { await store.turnOff(provider, client: client) }
            }
            Button("Cancel", role: .cancel) { confirmingOff = nil }
        } message: {
            Text("Everything already imported stays in your library.")
        }
        .alert("Couldn’t update imports", isPresented: Binding(
            get: { store.error != nil }, set: { if !$0 { store.error = nil } }
        )) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: {
            Text(store.error ?? "Please try again.")
        }
    }

    private func importCard(_ provider: NextImportProvider) -> some View {
        let state = store.state(provider)
        let isBusy = store.busy.contains(provider)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: provider.systemImage)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(state.isOn ? ZineTheme.onAccent : ZineTheme.primaryText)
                    .frame(width: 42, height: 42)
                    .background(state.isOn ? ZineTheme.brandAccent : ZineTheme.raised, in: .rect(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider.title)
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(ZineTheme.primaryText)
                    Text(store.isLoading ? "Checking…" : state.summary)
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(ZineTheme.secondaryText)
                }
                Spacer()
                if isBusy { ProgressView() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(provider.source)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text(provider.detail)
                    .font(.caption)
                    .foregroundStyle(ZineTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actionButton(provider, state: state)
                .disabled(isBusy || store.isLoading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22).stroke(ZineTheme.border.opacity(0.7), lineWidth: 1)
        }
        .accessibilityIdentifier("imports-\(provider.rawValue)")
    }

    @ViewBuilder
    private func actionButton(_ provider: NextImportProvider, state: NextImportState) -> some View {
        switch state {
        case .importing:
            Button("Turn Off") {
                ActionRowHaptics.play()
                confirmingOff = provider
            }
            .buttonStyle(.bordered)
            .tint(ZineTheme.secondaryText)
        case .needsReconnect:
            Button("Sign In Again") { turnOn(provider) }
                .buttonStyle(.borderedProminent)
                .tint(ZineTheme.brandAccent)
        case .paused:
            Button("Turn On Again") { turnOn(provider) }
                .buttonStyle(.borderedProminent)
                .tint(ZineTheme.brandAccent)
        case .notConnected:
            Button("Connect \(provider.title)") { turnOn(provider) }
                .buttonStyle(.borderedProminent)
                .tint(ZineTheme.brandAccent)
        }
    }

    private func turnOn(_ provider: NextImportProvider) {
        ActionRowHaptics.play()
        Task {
            await store.turnOn(provider, client: client) { provider in
                let oauth = try ProviderOAuth.importConfiguration(for: provider, app: .current)
                return try await authorizer.authorize(oauth)
            }
        }
    }
}
