import CoreGraphics
import XCTest
@testable import ZineCore

@MainActor
final class NextHomePagerTests: XCTestCase {
    private let width: CGFloat = 390

    /// A pager that records every reported change.
    private func makePager(selected: NextContentFilter? = nil) -> (NextHomePager, () -> [NextContentFilter]) {
        let pager = NextHomePager(selected: selected)
        var reported: [NextContentFilter] = []
        pager.onChange = { reported.append($0) }
        pager.scrolled(pager.probe(offset: CGFloat(pager.selectedIndex) * width, width: width))
        return (pager, { reported })
    }

    /// Feeds the offsets of a scroll from page `from` to page `to` in small steps, as
    /// `onScrollGeometryChange` would (reduced to index changes only).
    private func scroll(_ pager: NextHomePager, from: CGFloat, to: CGFloat, steps: Int = 40, width: CGFloat? = nil) {
        let width = width ?? self.width
        for step in 0...steps {
            let pages = from + (to - from) * CGFloat(step) / CGFloat(steps)
            let probe = pager.probe(offset: pages * width, width: width)
            if probe != pager.probe { pager.scrolled(probe) }
        }
    }

    func testIndexFlipsAtTheMidpointAndClampsAtBothEnds() {
        let count = NextContentFilter.allCases.count
        XCTAssertEqual(NextHomePager.index(offset: 0, width: width, count: count), 0)
        XCTAssertEqual(NextHomePager.index(offset: width * 0.49, width: width, count: count), 0)
        XCTAssertEqual(NextHomePager.index(offset: width * 0.5, width: width, count: count), 1)
        XCTAssertEqual(NextHomePager.index(offset: width * 1.51, width: width, count: count), 2)
        XCTAssertEqual(NextHomePager.index(offset: -120, width: width, count: count), 0, "Rubber-band before the first page")
        XCTAssertEqual(NextHomePager.index(offset: width * 4.4, width: width, count: count), 4)
        XCTAssertEqual(NextHomePager.index(offset: width * 9, width: width, count: count), 4, "Rubber-band after the last page")
        XCTAssertEqual(NextHomePager.index(offset: 100, width: 0, count: count), 0, "No width yet")
        XCTAssertEqual(NextHomePager.index(offset: .nan, width: width, count: count), 0)
    }

    func testASwipeSelectsTheNextPageOnceAtTheMidpoint() {
        let (pager, reported) = makePager()
        pager.dragBegan()
        scroll(pager, from: 0, to: 0.45)
        XCTAssertEqual(pager.selected, .all, "Short of the midpoint the selection stays")
        scroll(pager, from: 0.45, to: 0.55)
        XCTAssertEqual(pager.selected, .articles, "Past the midpoint the pill follows the finger")
        scroll(pager, from: 0.55, to: 1)
        pager.settled()
        XCTAssertEqual(pager.selected, .articles)
        XCTAssertEqual(reported(), [.articles])
        XCTAssertEqual(pager.changes, 1)
    }

    func testASwipeThatTurnsBackBeforeLettingGoReportsBothWays() {
        let (pager, reported) = makePager()
        pager.dragBegan()
        scroll(pager, from: 0, to: 0.7)
        scroll(pager, from: 0.7, to: 0)
        pager.settled()
        XCTAssertEqual(pager.selected, .all)
        XCTAssertEqual(reported(), [.articles, .all], "Each crossing is one change, so one haptic each")
    }

    func testSwipesStopAtBothEnds() {
        let (pager, reported) = makePager()
        pager.dragBegan()
        scroll(pager, from: 0, to: -0.4)
        pager.settled()
        XCTAssertEqual(pager.selected, .all)
        XCTAssertEqual(reported(), [])

        pager.select(.posts, animated: false)
        scroll(pager, from: 0, to: 4)
        pager.settled()
        pager.dragBegan()
        scroll(pager, from: 4, to: 4.6)
        pager.settled()
        XCTAssertEqual(pager.selected, .posts)
        XCTAssertEqual(reported(), [.posts], "Rubber-banding past the last page changes nothing")
    }

    func testATapSelectsAtOnceAndItsScrollNeverFeedsBack() {
        let (pager, reported) = makePager()
        pager.select(.podcasts)
        XCTAssertEqual(pager.selected, .podcasts, "The pill highlights before the pages move")
        XCTAssertEqual(pager.scrollRequest?.page, .podcasts)
        XCTAssertEqual(pager.scrollRequest?.animated, true)
        // The programmatic scroll passes Articles and Videos on its way.
        let expected: [NextContentFilter] = [.podcasts]
        for step in 0...60 {
            let probe = pager.probe(offset: CGFloat(step) / 60 * 3 * width, width: width)
            if probe != pager.probe { pager.scrolled(probe) }
            XCTAssertEqual(pager.selected, .podcasts, "No flicker through the pills in between (step \(step))")
        }
        pager.settled()
        XCTAssertEqual(pager.selected, .podcasts)
        XCTAssertEqual(reported(), expected)
        XCTAssertEqual(pager.changes, 1)
        XCTAssertNil(pager.target)
    }

    func testATapWithoutAnimationArrivesWithoutAScrollPhase() {
        let (pager, reported) = makePager()
        pager.select(.videos, animated: false)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        // Reduce Motion: the scroll view jumps straight there, and may never report a phase.
        pager.scrolled(pager.probe(offset: 2 * width, width: width))
        XCTAssertNil(pager.target, "Arriving ends the programmatic move")
        // A later swipe is the finger's again.
        scroll(pager, from: 2, to: 1)
        XCTAssertEqual(pager.selected, .articles)
        XCTAssertEqual(reported(), [.videos, .articles])
    }

    func testTappingTheSelectedPillChangesNothing() {
        let (pager, reported) = makePager()
        let before = pager.scrollRequest
        pager.select(.all)
        XCTAssertEqual(reported(), [])
        XCTAssertEqual(pager.changes, 0)
        XCTAssertNotEqual(pager.scrollRequest, before, "It still puts the page back in place")
        XCTAssertNil(pager.target, "Already there: nothing to wait for")
    }

    func testAFingerTakingOverAProgrammaticScrollOwnsTheSelection() {
        let (pager, reported) = makePager()
        pager.select(.posts)
        scroll(pager, from: 0, to: 1.2)
        XCTAssertEqual(pager.selected, .posts)
        pager.dragBegan()
        scroll(pager, from: 1.2, to: 1.0)
        pager.settled()
        XCTAssertEqual(pager.selected, .articles)
        XCTAssertEqual(reported(), [.posts, .articles])
    }

    func testEachRequestIsDistinct() {
        let (pager, _) = makePager()
        pager.select(.videos)
        let first = pager.scrollRequest
        pager.select(.videos)
        XCTAssertNotEqual(pager.scrollRequest, first)
        XCTAssertEqual(pager.scrollRequest?.page, .videos)
    }

    func testAWidthChangeKeepsTheSelectedPageAndRealigns() {
        let (pager, reported) = makePager(selected: .videos)
        XCTAssertEqual(pager.selected, .videos)
        let requests = pager.scrollRequest?.serial ?? 0
        // Unfolded: the old offset (2 * 390) against the new width (2 * 390 / 700 = 1.1) would read
        // as Articles.
        pager.scrolled(pager.probe(offset: 2 * width, width: 700))
        XCTAssertEqual(pager.selected, .videos, "A fold or unfold never changes the filter")
        XCTAssertEqual(pager.scrollRequest?.page, .videos)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        XCTAssertGreaterThan(pager.scrollRequest?.serial ?? 0, requests)
        // The realignment lands on the page; then swipes work at the new width.
        pager.scrolled(pager.probe(offset: 2 * 700, width: 700))
        XCTAssertNil(pager.target)
        scroll(pager, from: 2, to: 3, width: 700)
        XCTAssertEqual(pager.selected, .podcasts)

        // Folded again, the offset happening to read as the same page still realigns (the pager
        // may rest between pages).
        let before = pager.scrollRequest?.serial ?? 0
        pager.scrolled(pager.probe(offset: 1700, width: 540)) // 3.15 pages: Podcasts, between pages
        XCTAssertEqual(pager.selected, .podcasts)
        XCTAssertGreaterThan(pager.scrollRequest?.serial ?? 0, before)
        XCTAssertNil(pager.target, "Already on the page: nothing to wait for")
        XCTAssertEqual(reported(), [.podcasts])
    }

    /// Home taken out of the window under a pushed page and put back: a pass with no width, then
    /// the pager measured again with its offset reset to the first page. No finger chose that page,
    /// so the selection stays and its page is put back.
    func testComingBackWithAResetOffsetKeepsTheSelectedPage() {
        let (pager, reported) = makePager(selected: .videos)
        pager.scrolled(pager.probe(offset: 2 * width, width: 0))
        pager.scrolled(pager.probe(offset: 0, width: width))
        XCTAssertEqual(pager.selected, .videos, "The pill and the pages stay on Videos")
        XCTAssertEqual(pager.scrollRequest?.page, .videos)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        XCTAssertEqual(pager.target, .videos, "The offsets on the way back are ignored")
        pager.scrolled(pager.probe(offset: 2 * width, width: width))
        XCTAssertNil(pager.target)
        XCTAssertEqual(reported(), [])
    }

    func testInitialSelectionAndFirstGeometryAreNotChanges() {
        let (pager, reported) = makePager(selected: .posts)
        XCTAssertEqual(pager.selected, .posts)
        XCTAssertEqual(pager.changes, 0)
        XCTAssertEqual(reported(), [])
        XCTAssertNil(pager.scrollRequest, "The first measurement is not a resize")
        XCTAssertEqual(NextHomePager(selected: nil).selected, .all)
    }
}
