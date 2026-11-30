// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// Kaydırma bırakıldıktan sonraki atalet. Kabuk display-link tick'inde `step` çağırır.
public struct ScrollMomentum: Sendable {
    public private(set) var vx: Double
    public private(set) var vy: Double
    public var friction: Double
    public var stopSpeed: Double

    public init(vx: Double, vy: Double, friction: Double, stopSpeed: Double) {
        self.vx = vx; self.vy = vy; self.friction = friction; self.stopSpeed = stopSpeed
    }

    /// `dt` saniyelik kaydırma miktarını (px) döndürür; atalet bittiyse nil.
    /// Üstel sürtünme, adım boyutundan bağımsız (kapalı form): toplam yol = v / friction.
    public mutating func step(dt: Double) -> (dx: Double, dy: Double)? {
        guard dt > 0, (vx * vx + vy * vy).squareRoot() >= stopSpeed else { return nil }
        let decay = exp(-friction * dt)
        let k = friction > 0 ? (1 - decay) / friction : dt
        let d = (dx: vx * k, dy: vy * k)
        vx *= decay; vy *= decay
        return d
    }
}
