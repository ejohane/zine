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
        let count = NextContentFilter.home.count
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
        XCTAssertEqual(pager.selected, .videos, "Past the midpoint the pill follows the finger")
        scroll(pager, from: 0.55, to: 1)
        pager.settled()
        XCTAssertEqual(pager.selected, .videos)
        XCTAssertEqual(reported(), [.videos])
        XCTAssertEqual(pager.changes, 1)
    }

    func testASwipeThatTurnsBackBeforeLettingGoReportsBothWays() {
        let (pager, reported) = makePager()
        pager.dragBegan()
        scroll(pager, from: 0, to: 0.7)
        scroll(pager, from: 0.7, to: 0)
        pager.settled()
        XCTAssertEqual(pager.selected, .all)
        XCTAssertEqual(reported(), [.videos, .all], "Each crossing is one change, so one haptic each")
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
        pager.select(.articles)
        XCTAssertEqual(pager.selected, .articles, "The pill highlights before the pages move")
        XCTAssertEqual(pager.scrollRequest?.page, .articles)
        XCTAssertEqual(pager.scrollRequest?.animated, true)
        // The programmatic scroll passes Videos and Podcasts on its way.
        let expected: [NextContentFilter] = [.articles]
        for step in 0...60 {
            let probe = pager.probe(offset: CGFloat(step) / 60 * 3 * width, width: width)
            if probe != pager.probe { pager.scrolled(probe) }
            XCTAssertEqual(pager.selected, .articles, "No flicker through the pills in between (step \(step))")
        }
        pager.settled()
        XCTAssertEqual(pager.selected, .articles)
        XCTAssertEqual(reported(), expected)
        XCTAssertEqual(pager.changes, 1)
        XCTAssertNil(pager.target)
    }

    func testATapWithoutAnimationArrivesWithoutAScrollPhase() {
        let (pager, reported) = makePager()
        pager.select(.podcasts, animated: false)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        // Reduce Motion: the scroll view jumps straight there, and may never report a phase.
        pager.scrolled(pager.probe(offset: 2 * width, width: width))
        XCTAssertNil(pager.target, "Arriving ends the programmatic move")
        // A later swipe is the finger's again.
        scroll(pager, from: 2, to: 1)
        XCTAssertEqual(pager.selected, .videos)
        XCTAssertEqual(reported(), [.podcasts, .videos])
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
        XCTAssertEqual(pager.selected, .videos)
        XCTAssertEqual(reported(), [.posts, .videos])
    }

    func testEachRequestIsDistinct() {
        let (pager, _) = makePager()
        pager.select(.podcasts)
        let first = pager.scrollRequest
        pager.select(.podcasts)
        XCTAssertNotEqual(pager.scrollRequest, first)
        XCTAssertEqual(pager.scrollRequest?.page, .podcasts)
    }

    func testAWidthChangeKeepsTheSelectedPageAndRealigns() {
        let (pager, reported) = makePager(selected: .podcasts)
        XCTAssertEqual(pager.selected, .podcasts)
        let requests = pager.scrollRequest?.serial ?? 0
        // Unfolded: the old offset (2 * 390) against the new width (2 * 390 / 700 = 1.1) would read
        // as Videos.
        pager.scrolled(pager.probe(offset: 2 * width, width: 700))
        XCTAssertEqual(pager.selected, .podcasts, "A fold or unfold never changes the filter")
        XCTAssertEqual(pager.scrollRequest?.page, .podcasts)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        XCTAssertGreaterThan(pager.scrollRequest?.serial ?? 0, requests)
        // The realignment lands on the page; then swipes work at the new width.
        pager.scrolled(pager.probe(offset: 2 * 700, width: 700))
        XCTAssertNil(pager.target)
        scroll(pager, from: 2, to: 3, width: 700)
        XCTAssertEqual(pager.selected, .articles)

        // Folded again, the offset happening to read as the same page still realigns (the pager
        // may rest between pages).
        let before = pager.scrollRequest?.serial ?? 0
        pager.scrolled(pager.probe(offset: 1700, width: 540)) // 3.15 pages: Articles, between pages
        XCTAssertEqual(pager.selected, .articles)
        XCTAssertGreaterThan(pager.scrollRequest?.serial ?? 0, before)
        XCTAssertNil(pager.target, "Already on the page: nothing to wait for")
        XCTAssertEqual(reported(), [.articles])
    }

    /// Home taken out of the window under a pushed page and put back: a pass with no width, then
    /// the pager measured again with its offset reset to the first page. No finger chose that page,
    /// so the selection stays and its page is put back.
    func testComingBackWithAResetOffsetKeepsTheSelectedPage() {
        let (pager, reported) = makePager(selected: .podcasts)
        pager.scrolled(pager.probe(offset: 2 * width, width: 0))
        pager.scrolled(pager.probe(offset: 0, width: width))
        XCTAssertEqual(pager.selected, .podcasts, "The pill and the pages stay on Podcasts")
        XCTAssertEqual(pager.scrollRequest?.page, .podcasts)
        XCTAssertEqual(pager.scrollRequest?.animated, false)
        XCTAssertEqual(pager.target, .podcasts, "The offsets on the way back are ignored")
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

    /// The closed Duo: pages as wide as the safe area beside the side strip, and a scroll view that
    /// reports the strip both outside its container and as a trailing inset, so its visible width
    /// is about four fifths of a page. Swiping a page at a time must land on each page in turn
    /// (it used to read the third page as the fourth: Videos showing, Podcasts selected).
    func testPagesAreReadAgainstTheirOwnWidthBesideASideStrip() {
        let (pager, reported) = makePager()
        let page: CGFloat = 452, strip: CGFloat = 92
        let visible = page - strip
        pager.scrolled(pager.probe(offset: 0, pageWidth: page, visibleWidth: visible))
        var expected: [NextContentFilter] = []
        for index in 1..<pager.pages.count {
            pager.dragBegan()
            for step in 0...40 {
                let offset = (CGFloat(index - 1) + CGFloat(step) / 40) * page
                let probe = pager.probe(offset: offset, pageWidth: page, visibleWidth: visible)
                if probe != pager.probe { pager.scrolled(probe) }
            }
            pager.settled()
            XCTAssertEqual(pager.selected, pager.pages[index], "Swipe \(index) rests on its own page")
            expected.append(pager.pages[index])
        }
        XCTAssertEqual(reported(), expected, "One change per swipe, none past the page")
        XCTAssertEqual(pager.probe(offset: 0, pageWidth: page, visibleWidth: 0).width, 0, "Off screen has no width")
    }

    func testTheTabsRunAllVideosPodcastsArticlesPosts() {
        XCTAssertEqual(NextContentFilter.home, [.all, .videos, .podcasts, .articles, .posts])
        XCTAssertEqual(NextContentFilter.allCases, NextContentFilter.home + [.books], "Library adds Books")
        XCTAssertEqual(NextContentFilter.books.types, ["book"])
    }
}
