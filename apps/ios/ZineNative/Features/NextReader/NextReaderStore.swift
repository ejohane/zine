import Foundation
import Observation

/// The full-screen reader's state: the article's reader version, and where you are in it.
///
/// The document is kept in memory for the session (`NextReaderStore.kept`), so opening the same
/// article again shows at once. How far through you are is sent as a fraction of the article when
/// it has moved on enough, and once more when the reader closes.
@MainActor
@Observable
final class NextReaderStore {
    enum Phase: Equatable {
        case loading
        case ready(NextReaderDocument)
        /// The API has no reader version (`reasonCode`); the article opens on its site instead.
        case unavailable(String?)
        case failed(String)
    }

    private(set) var phase: Phase
    let itemID: String
    /// Where the reader opens: the saved fraction, when the last reading was in this reader.
    let startFraction: Double?

    private let client: NextAPIClient
    @ObservationIgnored private var sentFraction: Double?
    @ObservationIgnored private var latestFraction: Double?
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// The 25, 50 and 90 percent marks crossed in this reading (`item_progressed`).
    @ObservationIgnored private var milestones: NextProgressMilestones
    @ObservationIgnored private let openedAt: Date
    /// Called with each mark newly crossed and the seconds since the reader opened.
    @ObservationIgnored var onMilestone: ((_ percent: Int, _ seconds: TimeInterval) -> Void)?

    /// Documents read this session, by item id.
    private static var kept: [String: NextReaderDocument] = [:]

    init(itemID: String, progress: NextProgress? = nil, client: NextAPIClient) {
        self.itemID = itemID
        self.client = client
        let fraction = progress?.unit == "fraction" ? progress?.position : nil
        // A finished article, or one read to the very end, opens at the top again.
        startFraction = progress?.completedAt == nil ? fraction.flatMap { $0 > 0.01 && $0 < 0.98 ? $0 : nil } : nil
        sentFraction = fraction
        milestones = NextProgressMilestones(start: startFraction)
        openedAt = Date()
        if let known = Self.kept[itemID] { phase = .ready(known) } else { phase = .loading }
    }

    var document: NextReaderDocument? {
        if case let .ready(document) = phase { return document }
        return nil
    }

    func load() async {
        if case .ready = phase { return }
        phase = .loading
        do {
            let document = try await client.reader(itemID: itemID)
            if document.isReadable {
                Self.kept[itemID] = document
                phase = .ready(document)
            } else {
                phase = .unavailable(document.reasonCode)
            }
        } catch {
            phase = .failed(NextBookmarkStore.message(error))
        }
    }

    /// Called as the page scrolls. Sends the position when it has moved by a few percent.
    func reached(_ fraction: Double) {
        let fraction = min(1, max(0, fraction))
        latestFraction = fraction
        for percent in milestones.reach(fraction) {
            onMilestone?(percent, Date().timeIntervalSince(openedAt))
        }
        guard abs(fraction - (sentFraction ?? -1)) >= Self.step else { return }
        send(fraction)
    }

    /// Sends the latest position if it has not been sent; called when the reader closes.
    func flush() {
        guard let latestFraction, latestFraction != sentFraction else { return }
        send(latestFraction)
    }

    static let step = 0.05

    private func send(_ fraction: Double) {
        sentFraction = fraction
        let previous = sending
        let client = client
        let itemID = itemID
        sending = Task {
            await previous?.value
            // Best effort: a position that does not land is sent again with the next one.
            do {
                try await client.setReadingPosition(itemID: itemID, fraction: fraction)
            } catch {
                await MainActor.run { if self.sentFraction == fraction { self.sentFraction = nil } }
            }
        }
    }

    /// Waits for positions on their way (tests).
    func waitForPendingPosition() async {
        await sending?.value
    }

    /// Forgets the documents kept this session (tests).
    static func forgetKept() {
        kept = [:]
    }
}
