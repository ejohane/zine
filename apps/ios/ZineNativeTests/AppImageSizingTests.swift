import Nuke
import XCTest
@testable import ZineNative

/// Decode sizes, the prefetch window, the stand-in index and request keys: the arithmetic behind
/// pictures decoding at the size shown and being ready before they scroll in.
@MainActor
final class AppImageSizingTests: XCTestCase {
    func testBucketsRoundUpToAFewCanonicalSizes() {
        XCTAssertEqual(AppImageSizing.bucket(0), 16)
        XCTAssertEqual(AppImageSizing.bucket(1), 16)
        XCTAssertEqual(AppImageSizing.bucket(17), 32)
        XCTAssertEqual(AppImageSizing.bucket(54), 64)
        XCTAssertEqual(AppImageSizing.bucket(255), 256)
        XCTAssertEqual(AppImageSizing.bucket(256), 256)
        XCTAssertEqual(AppImageSizing.bucket(257), 288)
        XCTAssertEqual(AppImageSizing.bucket(1029), 1152)
        XCTAssertEqual(AppImageSizing.bucket(1110), 1152)
        XCTAssertEqual(AppImageSizing.bucket(10_000), AppImageSizing.maximum)
        XCTAssertEqual(AppImageSizing.bucket(.nan), 16)
    }

    func testABucketIsNeverSmallerAndAtMostAnEighthLargerOver128Pixels() {
        var previous = 0
        for length in 1...4096 {
            let bucket = AppImageSizing.bucket(CGFloat(length))
            XCTAssertGreaterThanOrEqual(bucket, length)
            XCTAssertGreaterThanOrEqual(bucket, previous, "buckets grow with the length")
            if length > 128 {
                XCTAssertLessThanOrEqual(Double(bucket) / Double(length), 1.125, "\(length) -> \(bucket)")
            }
            previous = bucket
        }
        // Few sizes: eight per doubling.
        let sizes = Set((1...4096).map { AppImageSizing.bucket(CGFloat($0)) })
        XCTAssertLessThan(sizes.count, 70)
    }

    func testNearlyTheSameBoxIsTheSameDecodeSize() {
        // The bookmark page's artwork and Home's big card on a phone are a few points apart.
        let card = AppImageSizing.pixelBox(points: CGSize(width: 370, height: 208), scale: 3)
        let artwork = AppImageSizing.pixelBox(points: CGSize(width: 372, height: 209.25), scale: 3)
        XCTAssertEqual(card, artwork)
        XCTAssertEqual(card, CGSize(width: 1152, height: 640))
        XCTAssertNil(AppImageSizing.pixelBox(points: .zero, scale: 3))
        XCTAssertNil(AppImageSizing.pixelBox(points: CGSize(width: 100, height: 0.5), scale: 3))
    }

    func testRequestKeysAreStableAndShareOneOriginal() throws {
        let url = try XCTUnwrap(URL(string: "https://api.example/v1/img/items/itm_1/thumbnail?v=0a1b2c3d"))
        let a = try XCTUnwrap(AppImagePipeline.request(for: url, points: CGSize(width: 370, height: 208), scale: 3))
        let b = try XCTUnwrap(AppImagePipeline.request(for: url, points: CGSize(width: 371, height: 208), scale: 3))
        let pipeline = AppImagePipeline.shared
        XCTAssertEqual(pipeline.cache.makeDataCacheKey(for: a), pipeline.cache.makeDataCacheKey(for: b))
        XCTAssertTrue(pipeline.cache.makeDataCacheKey(for: a).hasPrefix(url.absoluteString))
        // Every size keeps the original under the bare URL.
        XCTAssertEqual(pipeline.cache.makeDataCacheKey(for: ImageRequest(url: url)), url.absoluteString)
        XCTAssertTrue(a.processors.isEmpty, "decoded small, never resized after")
        XCTAssertNotNil(a.thumbnail)
        let small = try XCTUnwrap(AppImagePipeline.request(for: url, points: CGSize(width: 58, height: 58), scale: 3))
        XCTAssertNotEqual(pipeline.cache.makeDataCacheKey(for: a), pipeline.cache.makeDataCacheKey(for: small))
    }

    func testMemoryBudgetSuitsAPhone() {
        XCTAssertEqual(AppImageSizing.memoryCostLimit(physicalMemory: 1 << 30), 64 << 20)
        XCTAssertEqual(AppImageSizing.memoryCostLimit(physicalMemory: 3 << 30), (3 << 30) / 20)
        XCTAssertEqual(AppImageSizing.memoryCostLimit(physicalMemory: 8 << 30), 192 << 20)
        XCTAssertEqual(AppImagePipeline.memoryCache.costLimit,
                       AppImageSizing.memoryCostLimit(physicalMemory: ProcessInfo.processInfo.physicalMemory))
    }

    func testPrefetchWindowRunsAheadInTheDirectionOfTravel() {
        var window = AppImagePrefetchWindow(ahead: 3, behind: 1)
        var step = window.shown(0, count: 10)
        XCTAssertEqual(step.wanted, [1, 2, 3])
        XCTAssertEqual(step.keep, 0...3)
        step = window.shown(5, count: 10)
        XCTAssertEqual(step.wanted, [6, 7, 8])
        XCTAssertEqual(step.keep, 4...8)
        step = window.shown(8, count: 10)
        XCTAssertEqual(step.wanted, [9])
        XCTAssertEqual(step.keep, 7...9)
        // Scrolling back up looks up.
        step = window.shown(6, count: 10)
        XCTAssertEqual(step.wanted, [5, 4, 3])
        XCTAssertEqual(step.keep, 3...7)
        // The same card again keeps the direction.
        step = window.shown(6, count: 10)
        XCTAssertEqual(step.wanted, [5, 4, 3])
        XCTAssertTrue(window.shown(0, count: 0).wanted.isEmpty)
        XCTAssertEqual(window.shown(50, count: 4).keep.upperBound, 3)
    }

    func testVariantIndexIsBounded() {
        var index = AppImageVariantIndex<Int, Int>(pictureLimit: 8, variantLimit: 2)
        index.record(1, of: 0)
        index.record(2, of: 0)
        index.record(3, of: 0)
        XCTAssertEqual(index.variants(of: 0), [3, 2])
        index.record(2, of: 0)
        XCTAssertEqual(index.variants(of: 0), [2, 3])
        for picture in 1...100 {
            index.record(0, of: picture)
            index.record(0, of: 0) // kept in use
            XCTAssertLessThanOrEqual(index.count, 8)
        }
        XCTAssertEqual(index.variants(of: 0), [0, 2], "the picture in use is kept")
        XCTAssertEqual(index.variants(of: 100), [0])
        XCTAssertTrue(index.variants(of: 1).isEmpty, "the oldest are forgotten")
        index.removeAll()
        XCTAssertEqual(index.count, 0)
    }

    func testCardPicturesMatchWhatTheCardDraws() throws {
        let url = try XCTUnwrap(URL(string: "https://api.example/v1/img/items/itm_1/thumbnail?v=1"))
        let avatar = try XCTUnwrap(URL(string: "https://api.example/v1/img/items/itm_1/creator?v=2"))
        let item = NextCardItem(
            id: "itm_1", kind: .video, url: url, title: "A",
            creator: .init(name: "C", handle: nil, avatarURL: avatar), pictureURL: url)
        let hero = NextCardPictures.requests(
            item, size: .large(stage: 208), scale: 0.88, width: 370, displayScale: 3)
        XCTAssertEqual(hero.compactMap(\.url), [url, avatar])
        let stage = try XCTUnwrap(AppImagePipeline.request(for: url, points: CGSize(width: 370, height: 208), scale: 3))
        XCTAssertEqual(hero.first?.thumbnail, stage.thumbnail)
        let row = NextCardPictures.requests(item, size: .row, scale: 1, width: 200, displayScale: 3)
        let thumb = try XCTUnwrap(AppImagePipeline.request(
            for: url, points: NextCardPictures.rowThumb(item, height: NextCardPictures.rowHeight(scale: 1)), scale: 3))
        XCTAssertEqual(row.first?.thumbnail, thumb.thumbnail)
    }

    /// A row drops the slot of a picture that is gone, and keeps one that only failed for now.
    @MainActor func testOnlyAnAddressWithoutAPictureIsDead() {
        func failed(_ cause: Error) -> Error { ImagePipeline.Error.dataLoadingFailed(error: cause) }
        XCTAssertTrue(AppImagePipeline.isDead(failed(DataLoader.Error.statusCodeUnacceptable(404))))
        XCTAssertTrue(AppImagePipeline.isDead(ImagePipeline.Error.dataIsEmpty))
        XCTAssertFalse(AppImagePipeline.isDead(failed(DataLoader.Error.statusCodeUnacceptable(429))))
        XCTAssertFalse(AppImagePipeline.isDead(failed(DataLoader.Error.statusCodeUnacceptable(503))))
        XCTAssertFalse(AppImagePipeline.isDead(failed(URLError(.notConnectedToInternet))))
    }
}
