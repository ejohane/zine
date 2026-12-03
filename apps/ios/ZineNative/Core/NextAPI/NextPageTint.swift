import Foundation

// The bookmark page colour, ported from apps/next-web (`tintFromPixels` in `bookmark.ts`).

enum NextPageTint {
    struct Color: Hashable, Sendable {
        var red: UInt8
        var green: UInt8
        var blue: UInt8

        /// "#RRGGBB", upper case.
        var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    }

    /// The page colour when a picture has no colour of its own, or cannot be read.
    static let neutral = Color(red: 0x14, green: 0x14, blue: 0x16)

    /// An HSL colour, each part 0...1, as the web's `hslToHex` rounds it.
    static func color(hue h: Double, saturation s: Double, lightness l: Double) -> Color {
        let a = s * min(l, 1 - l)
        func channel(_ n: Double) -> UInt8 {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
            let value = l - a * max(-1, min(k - 3, 9 - k, 1))
            return UInt8(clamping: Int(NextBookmarkText.jsRound(value * 255)))
        }
        return Color(red: channel(0), green: channel(8), blue: channel(4))
    }

    /// The page colour for a picture, from its RGBA pixels: the commonest hue among the pixels that
    /// have one, darkened so white text reads on it. A picture that is mostly black, white or grey
    /// (under 8% coloured pixels) gives the neutral near-black instead.
    static func tint(fromRGBA data: [UInt8]) -> Color {
        struct Bucket { var count = 0; var x = 0.0; var y = 0.0; var s = 0.0 }
        var buckets: [Int: Bucket] = [:]
        // Insertion order, so the first bucket to reach the top count wins a tie, as on the web.
        var order: [Int] = []
        var coloured = 0
        let total = data.count / 4
        for i in stride(from: 0, to: total * 4, by: 4) {
            if data[i + 3] < 128 { continue }
            let r = Double(data[i]) / 255, g = Double(data[i + 1]) / 255, b = Double(data[i + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b)
            let l = (high + low) / 2
            let d = high - low
            if d == 0 { continue }
            let s = d / (1 - abs(2 * l - 1))
            if s <= 0.25 || l <= 0.12 || l >= 0.9 { continue }
            var h = high == r ? ((g - b) / d).truncatingRemainder(dividingBy: 6)
                : high == g ? (b - r) / d + 2 : (r - g) / d + 4
            h = (h / 6 + 1).truncatingRemainder(dividingBy: 1)
            coloured += 1
            let key = Int(NextBookmarkText.jsRound(h * 24)) % 24
            if buckets[key] == nil { order.append(key) }
            var bucket = buckets[key, default: Bucket()]
            bucket.count += 1
            // Hues are averaged as angles so reds either side of zero do not cancel out.
            bucket.x += cos(h * 2 * .pi)
            bucket.y += sin(h * 2 * .pi)
            bucket.s += s
            buckets[key] = bucket
        }
        if total == 0 || Double(coloured) < Double(total) * 0.08 { return neutral }
        var best = buckets[order[0]]!
        for key in order.dropFirst() where buckets[key]!.count > best.count { best = buckets[key]! }
        let hue = (atan2(best.y, best.x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
        return color(hue: hue, saturation: min(0.55, best.s / Double(best.count)), lightness: 0.22)
    }
}
