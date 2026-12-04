import CoreGraphics

/// How a picture is decoded: the pixel box it is shrunk to while it is decoded (never decoded
/// whole and resized after), rounded up to a small set of canonical sizes so the same picture
/// shown at nearly the same size, on another screen or after a relaunch, is one cache entry.
///
/// Pure arithmetic, no UIKit or Nuke, so it can be tested on its own.
enum AppImageSizing {
    /// How a picture fills its box.
    enum Fit: Hashable, Sendable {
        /// Covers the box; the view crops what falls outside.
        case fill
        /// Fits inside the box, whole.
        case fit
    }

    /// The smallest and largest decode lengths, in pixels.
    static let minimum = 16
    static let maximum = 4096

    /// Rounds a length in pixels up to the ladder: eight steps per doubling (16-pixel steps up to
    /// 256, 32 up to 512, 64 up to 1024, 128 up to 2048, 256 after), so a picture is decoded at
    /// most an eighth larger than shown along each side once it is over 128 pixels, and two
    /// boxes a few points apart share a size.
    static func bucket(_ pixels: CGFloat) -> Int {
        guard pixels.isFinite, pixels > CGFloat(minimum) else { return minimum }
        let length = min(Int(pixels.rounded(.up)), maximum)
        var step = minimum
        while step * 16 <= length { step *= 2 }
        return min(maximum, (length + step - 1) / step * step)
    }

    /// The canonical decode box, in pixels, for a box of `points` drawn at `scale`; nil for an
    /// empty box (a view not laid out yet), so nothing is decoded at a size nobody sees.
    static func pixelBox(points: CGSize, scale: CGFloat) -> CGSize? {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        guard points.width.isFinite, points.height.isFinite, points.width >= 1, points.height >= 1 else {
            return nil
        }
        return CGSize(width: bucket(points.width * scale), height: bucket(points.height * scale))
    }

    /// The memory cache's budget for decoded pictures: a twentieth of the device's memory, at
    /// least 64 MB and at most 192 MB. Downsampled, a phone's Home is about 3 MB per block, so
    /// this holds several screens either way of where you are and everything a Back returns to,
    /// without letting a long scroll grow the app's footprint.
    static func memoryCostLimit(physicalMemory: UInt64) -> Int {
        let share = Int(min(physicalMemory / 20, UInt64(Int.max)))
        return min(192 << 20, max(64 << 20, share))
    }
}

/// Which pictures to prefetch as a list scrolls: the next `ahead` positions in the direction of
/// travel; anything started more than `behind` positions behind the one just shown, or beyond the
/// window ahead, is cancelled. Positions are a page's cards top to bottom.
struct AppImagePrefetchWindow: Equatable, Sendable {
    var ahead: Int
    var behind: Int
    private(set) var last: Int?
    private(set) var downward = true

    init(ahead: Int, behind: Int) {
        self.ahead = ahead
        self.behind = behind
    }

    /// The positions worth having loaded once position `index` of `count` has been shown, nearest
    /// first, and the range outside which a started prefetch is no longer worth finishing.
    mutating func shown(_ index: Int, count: Int) -> (wanted: [Int], keep: ClosedRange<Int>) {
        guard count > 0 else { return ([], 0...0) }
        let index = min(max(0, index), count - 1)
        if let last, index != last { downward = index > last }
        last = index
        let wanted: [Int]
        let keep: ClosedRange<Int>
        if downward {
            wanted = Array((index + 1)..<min(count, index + 1 + ahead))
            keep = max(0, index - behind)...min(count - 1, index + ahead)
        } else {
            wanted = Array(stride(from: index - 1, through: max(0, index - ahead), by: -1))
            keep = max(0, index - ahead)...min(count - 1, index + behind)
        }
        return (wanted, keep)
    }
}

/// The decode sizes of each picture seen so far, by picture, so a view that wants a size not in
/// memory yet can draw another size of the same picture that is (the card's picture as the
/// bookmark page's artwork while the larger one loads). Bounded: a few sizes per picture, and the
/// pictures used longest ago are forgotten first.
struct AppImageVariantIndex<Picture: Hashable, Variant: Hashable> {
    let pictureLimit: Int
    let variantLimit: Int
    private var variants: [Picture: [Variant]] = [:]
    /// Pictures in the order they were last recorded, oldest first; compacted as it grows.
    private var order: [Picture] = []

    init(pictureLimit: Int = 2000, variantLimit: Int = 4) {
        self.pictureLimit = max(1, pictureLimit)
        self.variantLimit = max(1, variantLimit)
    }

    var count: Int { variants.count }

    /// Notes that `variant` of `picture` has been asked for; the newest variant comes first.
    mutating func record(_ variant: Variant, of picture: Picture) {
        var list = variants[picture] ?? []
        if list.first != variant {
            list.removeAll { $0 == variant }
            list.insert(variant, at: 0)
            if list.count > variantLimit { list.removeLast(list.count - variantLimit) }
            variants[picture] = list
        }
        if order.last != picture { order.append(picture) }
        if variants.count > pictureLimit { evict() }
        if order.count > pictureLimit * 2 { compact() }
    }

    /// The variants recorded for `picture`, newest first.
    func variants(of picture: Picture) -> [Variant] {
        variants[picture] ?? []
    }

    mutating func removeAll() {
        variants.removeAll()
        order.removeAll()
    }

    /// Forgets the pictures recorded longest ago until a quarter of the room is free.
    private mutating func evict() {
        compact()
        let target = pictureLimit * 3 / 4
        var dropped = 0
        while variants.count > target, dropped < order.count {
            variants[order[dropped]] = nil
            dropped += 1
        }
        order.removeFirst(dropped)
    }

    /// Keeps only each picture's latest place in `order`.
    private mutating func compact() {
        var seen = Set<Picture>()
        var latest: [Picture] = []
        for picture in order.reversed() where variants[picture] != nil && seen.insert(picture).inserted {
            latest.append(picture)
        }
        order = latest.reversed()
    }
}
