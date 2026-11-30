// Created by Semih Silistre / https://ssilistre.dev
// Saf ekran geometrisi. Kabuk ekran listesini CGDisplayBounds ile verir (global pt, sol-üst orijin).

extension Rect {
    /// Yarı açık aralık: sol/üst kenar içeride, sağ/alt kenar dışarıda (CGDisplayBounds ile aynı).
    public func contains(_ p: Point) -> Bool {
        p.x >= x && p.x < x + width && p.y >= y && p.y < y + height
    }
}

public enum ScreenMath {
    /// Noktanın dikdörtgene uzaklığının karesi (içindeyse 0).
    static func distanceSquared(_ p: Point, to r: Rect) -> Double {
        let dx = max(r.x - p.x, 0, p.x - (r.x + r.width))
        let dy = max(r.y - p.y, 0, p.y - (r.y + r.height))
        return dx * dx + dy * dy
    }

    /// Noktayı içeren dikdörtgen; yoksa en yakını; liste boşsa nil.
    public static func rect(containingOrNearest p: Point, in rects: [Rect]) -> Rect? {
        if let hit = rects.first(where: { $0.contains(p) }) { return hit }
        return rects.min { distanceSquared(p, to: $0) < distanceSquared(p, to: $1) }
    }

    /// Noktayı dikdörtgenler birleşimine kırpar: içerideyse aynen, değilse en yakın dikdörtgenin içine çeker.
    /// Liste boşsa nokta olduğu gibi döner.
    public static func clamp(_ p: Point, to rects: [Rect]) -> Point {
        guard let r = rect(containingOrNearest: p, in: rects), !r.contains(p) else { return p }
        // Sağ/alt kenar dışarıda sayıldığı için bir ulp içeri çekilir.
        return Point(x: min(max(p.x, r.x), (r.x + r.width).nextDown),
                     y: min(max(p.y, r.y), (r.y + r.height).nextDown))
    }
}
