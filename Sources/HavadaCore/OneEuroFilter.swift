// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// One Euro filtresi (Casiez 2012). Hız düşükken güçlü yumuşatır (titreme yok), hız artınca kesim
/// frekansını yükseltir (gecikme yok). Zaman yalnız `time` parametresinden gelir; dt gerçek
/// zaman damgalarından hesaplanır, sabit kare hızı varsayılmaz.
public struct OneEuroFilter: Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double
    /// Bu hızın (scale'e bölünmüş birim/sn) altı "gürültü" sayılır: kesim frekansını yükseltmez.
    /// 0 = klasik One Euro.
    public var speedFloor = 0.0
    /// Son filtrelenmiş değer (ilk örnekten önce 0).
    public private(set) var value = 0.0
    /// Son filtrelenmiş türev (birim/sn).
    public private(set) var derivative = 0.0
    private var lastTime = 0.0
    private var lastRaw = 0.0
    private var primed = false

    public init(minCutoff: Double, beta: Double, dCutoff: Double) {
        self.minCutoff = minCutoff; self.beta = beta; self.dCutoff = dCutoff
    }

    public mutating func reset() { primed = false; value = 0; derivative = 0 }

    /// `scale`: hız, kesim frekansını belirlerken bu değere bölünür (ör. el birimine çevirmek için).
    /// İlk örnek (ya da reset sonrası) olduğu gibi döner. dt <= 0 ise durum değişmez.
    @discardableResult
    public mutating func filter(_ x: Double, time: Double, scale: Double = 1) -> Double {
        guard primed else { primed = true; lastTime = time; lastRaw = x; value = x; derivative = 0; return x }
        let dt = time - lastTime
        guard dt > 0 else { return value }
        lastTime = time
        // Türev, önceki HAM örnekten alınır (Casiez); filtrelenmiş değerden alınırsa gecikme hatası hız sanılır.
        let dx = (x - lastRaw) / dt
        lastRaw = x
        derivative += OneEuroFilter.alpha(dCutoff, dt) * (dx - derivative)
        let sc = max(scale, 1e-9)
        let cutoff = minCutoff + beta * max(abs(derivative) / sc - speedFloor, 0)
        value += OneEuroFilter.alpha(cutoff, dt) * (x - value)
        return value
    }

    static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        1 / (1 + 1 / (2 * Double.pi * cutoff) / dt)
    }
}

/// 2B One Euro: tek ortak kesim frekansı (hız büyüklüğünden), eksenler eşit yumuşar.
public struct OneEuroFilter2D: Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double
    /// Bu hızın (scale'e bölünmüş birim/sn) altı "gürültü" sayılır: kesim frekansını yükseltmez.
    /// 0 = klasik One Euro.
    public var speedFloor = 0.0
    public private(set) var value = Point.zero
    public private(set) var derivative = Point.zero
    private var lastTime = 0.0
    private var lastRaw = Point.zero
    private var primed = false

    public init(minCutoff: Double, beta: Double, dCutoff: Double) {
        self.minCutoff = minCutoff; self.beta = beta; self.dCutoff = dCutoff
    }

    public mutating func reset() { primed = false; value = .zero; derivative = .zero }

    @discardableResult
    public mutating func filter(_ p: Point, time: Double, scale: Double = 1) -> Point {
        guard primed else { primed = true; lastTime = time; lastRaw = p; value = p; derivative = .zero; return p }
        let dt = time - lastTime
        guard dt > 0 else { return value }
        lastTime = time
        let ad = OneEuroFilter.alpha(dCutoff, dt)
        derivative.x += ad * ((p.x - lastRaw.x) / dt - derivative.x)
        derivative.y += ad * ((p.y - lastRaw.y) / dt - derivative.y)
        lastRaw = p
        let speed = (derivative.x * derivative.x + derivative.y * derivative.y).squareRoot()
        let sc = max(scale, 1e-9)
        let a = OneEuroFilter.alpha(minCutoff + beta * max(speed / sc - speedFloor, 0), dt)
        value.x += a * (p.x - value.x)
        value.y += a * (p.y - value.y)
        return value
    }
}
