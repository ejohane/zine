import Foundation
import XCTest
@testable import ZineCore

final class NextImportsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testDecodesImportsAndSkipsAProviderThisBuildDoesNotKnow() throws {
        struct List: Decodable { var imports: NextLossyArray<NextImport> }
        let list = try decode(List.self, #"""
        {"imports":[
          {"id":"imp_1","provider":"spotify","target":"spotify:saved-episodes","status":"active",
           "backfill":"pending","importedCount":3,"lastSuccessAt":null,"lastErrorCode":null,
           "nextPollAt":"2026-12-08T04:17:00.000Z","createdAt":"2026-12-08T03:00:00.000Z"},
          {"id":"imp_2","provider":"pocket","target":"x","status":"active","backfill":"none","importedCount":0}
        ]}
        """#)
        XCTAssertEqual(list.imports.values.map(\.provider), [.spotify])
        XCTAssertEqual(list.imports.values.first?.importedCount, 3)
    }

    func testStateFollowsTheConnectionAndTheImport() {
        let spotify = NextImport(
            id: "imp_1", provider: .spotify, target: "spotify:saved-episodes", status: "active",
            backfill: "done", importedCount: 1)
        let active = [NextConnection(provider: "spotify", status: "active")]

        XCTAssertEqual(NextImportState(provider: .spotify, connections: [], imports: []), .notConnected)
        XCTAssertEqual(
            NextImportState(provider: .spotify, connections: active, imports: []), .notConnected,
            "Connected but not importing still offers Connect, which only starts the import")
        XCTAssertEqual(
            NextImportState(provider: .spotify, connections: active, imports: [spotify]),
            .importing(count: 1, backfilling: false))
        XCTAssertEqual(
            NextImportState(provider: .spotify, connections: active, imports: [spotify]).summary,
            "On · 1 save imported")

        var pending = spotify
        pending.backfill = "pending"
        XCTAssertEqual(
            NextImportState(provider: .spotify, connections: active, imports: [pending]),
            .importing(count: 1, backfilling: true))

        let expired = [NextConnection(provider: "spotify", status: "reauthorization_required")]
        XCTAssertEqual(
            NextImportState(provider: .spotify, connections: expired, imports: [spotify]), .needsReconnect)
    }

    func testYouTubeImportsReadTheGoogleConnection() {
        let google = [NextConnection(provider: "google", status: "active")]
        let paused = NextImport(
            id: "imp_y", provider: .youtube, target: "youtube:playlist:PL1", status: "paused",
            backfill: "done", importedCount: 9, lastErrorCode: "youtube_playlist_missing")
        let state = NextImportState(provider: .youtube, connections: google, imports: [paused])
        XCTAssertEqual(state, .paused("youtube_playlist_missing"))
        XCTAssertEqual(state.summary, "Paused · the Zine playlist is gone")
        XCTAssertFalse(state.isOn)
    }

    func testOnlyXSkipsWhatWasSavedBeforeConnecting() {
        XCTAssertTrue(NextImportProvider.spotify.backfills)
        XCTAssertTrue(NextImportProvider.youtube.backfills)
        XCTAssertFalse(NextImportProvider.x.backfills)
        XCTAssertEqual(NextImportProvider.youtube.connection, "google")
        XCTAssertEqual(NextImportProvider.x.connection, "x")
    }
}
