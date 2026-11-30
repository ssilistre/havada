// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// 30–60 fps kamera hedefini ekran yenileme hızında (60–120 Hz) akıcı imlece çevirir:
/// her ekran karesinde hedefe üstel yaklaşır. Kabuk display-link tick'inde `step` çağırır.
public struct CursorGlide: Sendable {
    public private(set) var position: Point
    public private(set) var target: Point
    public var tau: Double

    public init(position: Point, tau: Double) {
        self.position = position; self.target = position; self.tau = tau
    }

    public mutating func setTarget(_ p: Point) { target = p }

    /// Yaklaşmadan anında taşır.
    public mutating func snap(to p: Point) { position = p; target = p }

    /// `dt` saniye ilerletir. Konum değiştiyse yeni konumu, değişmediyse nil döndürür.
    /// Hedefe 0.05 pt'den yakınsa hedefe oturur (bu çağrı oturduğu konumu döndürür), sonrakiler nil.
    public mutating func step(dt: Double) -> Point? {
        guard position != target, dt > 0 else { return nil }
        let k = tau > 0 ? 1 - exp(-dt / tau) : 1
        let nx = position.x + (target.x - position.x) * k
        let ny = position.y + (target.y - position.y) * k
        let dx = target.x - nx, dy = target.y - ny
        position = (dx * dx + dy * dy).squareRoot() < 0.05 ? target : Point(x: nx, y: ny)
        return position
    }
}
