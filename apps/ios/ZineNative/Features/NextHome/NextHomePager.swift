import CoreGraphics
import Observation

/// New Home's filter pager, without any view: the pages in order, the selected one, and the rules
/// that move the selection. The view reports the pager's scroll offset reduced to a page index (so
/// it reports only when the index changes, never every frame), the start of a drag and the end of
/// scrolling; a tapped pill calls `select`. Every change of `selected` is reported once, through
/// `changes` and `onChange`, whether it came from a tap or a swipe.
///
/// A swipe moves the selection as soon as it crosses the midpoint between two pages, so the pill
/// follows the finger. A tap moves it at once and asks the view to scroll to the page
/// (`scrollRequest`); the offsets that scroll passes through are ignored until it arrives, so the
/// pills never flicker through the pages in between and the scroll never feeds back into the
/// selection.
@MainActor
@Observable
final class NextHomePager {
    /// A request for the view to scroll the pager to `page`. `serial` makes each request distinct,
    /// so asking twice for the same page scrolls twice.
    struct ScrollRequest: Equatable {
        var page: NextContentFilter
        var animated: Bool
        var serial: Int
    }

    /// Where the pager's scroll view is, reduced to what the selection needs: the page under the
    /// middle of the view and the page width it was measured with.
    struct Probe: Equatable {
        var index: Int
        var width: CGFloat
    }

    let pages: [NextContentFilter]
    /// The filter whose page is showing, or the page the finger has dragged past the midpoint of.
    private(set) var selected: NextContentFilter
    /// The latest scroll the view should perform.
    private(set) var scrollRequest: ScrollRequest?
    /// How many times `selected` has changed (each tap or swipe that changed it counts once).
    @ObservationIgnored private(set) var changes = 0
    /// Called once per change of `selected`, on the main actor (the view plays the haptic here).
    @ObservationIgnored var onChange: ((NextContentFilter) -> Void)?
    /// A programmatic scroll on its way to this page: offsets are ignored until it gets there.
    @ObservationIgnored private(set) var target: NextContentFilter?
    /// The page index and width the view last reported.
    @ObservationIgnored private(set) var probe: Probe?

    init(pages: [NextContentFilter] = NextContentFilter.allCases, selected: NextContentFilter? = nil) {
        precondition(!pages.isEmpty, "A pager needs at least one page")
        self.pages = pages
        self.selected = selected.flatMap { pages.contains($0) ? $0 : nil } ?? pages[0]
    }

    var selectedIndex: Int { pages.firstIndex(of: selected) ?? 0 }

    /// The page under the middle of a pager scrolled to `offset` (points from the first page's
    /// leading edge) with pages `width` wide: the index flips when the offset crosses the midpoint
    /// between two pages, and is clamped to the pages there are (a rubber-band past either end
    /// stays on the end page).
    static func index(offset: CGFloat, width: CGFloat, count: Int) -> Int {
        guard width > 0, count > 0, offset.isFinite else { return 0 }
        let raw = (offset / width).rounded(.toNearestOrAwayFromZero)
        return Int(min(max(raw, 0), CGFloat(count - 1)))
    }

    func probe(offset: CGFloat, width: CGFloat) -> Probe {
        Probe(index: Self.index(offset: offset, width: width, count: pages.count), width: width)
    }

    /// The probe for the pager view: pages laid out `pageWidth` apart, scrolled to `offset`, in a
    /// scroll view whose visible width (its container less its content insets) is `visibleWidth`.
    /// The index is read against the pages' own width, never the visible width: with a side strip
    /// (the closed Duo's) the scroll view can report the strip both outside its container and as a
    /// content inset, so the visible width came out about a fifth short of a page and a swipe to
    /// the third page read as the fourth. A scroll view with no width (off screen) still reports
    /// none, so coming back counts as a change of width.
    func probe(offset: CGFloat, pageWidth: CGFloat, visibleWidth: CGFloat) -> Probe {
        probe(offset: offset, width: visibleWidth > 0 ? pageWidth : 0)
    }

    /// A tapped pill: selects its page at once and asks the view to scroll there.
    func select(_ page: NextContentFilter, animated: Bool = true) {
        guard pages.contains(page) else { return }
        if page != selected {
            selected = page
            report()
        }
        // Scroll even when already selected, in case the pager rests short of the page.
        if probe?.index != pages.firstIndex(of: page) { target = page }
        request(page, animated: animated)
    }

    /// The pager's offset, reduced to a page index, changed (or its page width did).
    func scrolled(_ new: Probe) {
        let old = probe
        probe = new
        guard new.width > 0 else { return }
        if let old, old.width != new.width {
            // Folded or unfolded, or measured again after a pass with no width (off screen): the
            // offset was measured against another width, or reset while there was none, so it says
            // nothing about where the finger is. Keep the selection and put its page back in place.
            target = new.index == selectedIndex ? nil : selected
            request(selected, animated: false)
            return
        }
        if let target {
            // A programmatic scroll passes through the pages between; it is done when it arrives.
            if pages.indices.contains(new.index), pages[new.index] == target { self.target = nil }
            return
        }
        adopt(new.index)
    }

    /// A finger has started dragging the pager: it owns the selection from here, even if a
    /// programmatic scroll was still on its way.
    func dragBegan() {
        target = nil
    }

    /// Scrolling has come to rest: the page it rests on is the selection.
    func settled() {
        target = nil
        if let probe { adopt(probe.index) }
    }

    private func adopt(_ index: Int) {
        guard pages.indices.contains(index), pages[index] != selected else { return }
        selected = pages[index]
        report()
    }

    private func report() {
        changes += 1
        onChange?(selected)
    }

    private func request(_ page: NextContentFilter, animated: Bool) {
        scrollRequest = ScrollRequest(page: page, animated: animated, serial: (scrollRequest?.serial ?? 0) + 1)
    }
}
