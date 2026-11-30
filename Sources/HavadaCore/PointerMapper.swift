// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// Avuç konumunu imleç hedefine çevirir. Durumludur; her kamera karesinde `update` çağrılır.
/// Kabuk `reset()`'i el kaybolunca çağırır; ayrıca kareler arası boşluk `config.dropoutGrace`'i
/// aşarsa (ya da zaman geri giderse) mapper kendini sıfırlar: yeniden girişte imleç sıçramaz.
public struct PointerMapper: Sendable {
    public var config: Config
    /// Filtrelenmiş avuç hızı, el birimi/sn, en-boy düzeltmeli (x sağa, y aşağı).
    public private(set) var velocity = Point.zero
    /// Son güncellemedeki filtrelenmiş avuç yer değiştirmesi, el birimi (aynı eksenler).
    public private(set) var delta = Point.zero
    /// Filtrelenmiş avuç, en-boy düzeltmeli kamera uzayı (x aspect ile çarpılmış, birim = kadraj yüksekliği).
    public private(set) var filteredPalm = Point.zero

    private var filter: OneEuroFilter2D
    private var primed = false
    private var lastTime = 0.0
    private var scaleLP = 0.0
    /// Göreli kipte ileri tahminin imlece eklediği ofset (pt). Ofsetin DEĞİŞİMİ eklenir; böylece duruşta toplam tam sıfırlanır.
    private var predOffset = Point.zero
    private var lastOutput: Point?
    /// Hız sınırından artakalan yer değiştirme (pt); sonraki karelerde eritilir, kaybolmaz.
    private var pending = Point.zero
    /// Backlash çapası: imleci süren nokta. Filtrelenmiş avuç çapadan `pointerBacklash` (el birimi) uzaklaşana
    /// kadar çapa durur; sonra gecikmesiz, aradaki mesafeyi koruyarak izler.
    private var anchor = Point.zero
    /// Çapa sürükleniyorsa (gerçek hareket) bu zamana kadar filtre `pointerTrackCutoff` ile yumuşatılır.
    private var trackUntil = -Double.infinity
    /// Ölçek alçak geçiren zaman sabiti (sn): handScale gürültülü, yavaş izlenir.
    private let scaleTau = 0.5
    /// (Yeniden) yakalamadan sonra bu kadar süre hareket üretilmez: filtre ilk (gürültülü) örnekten
    /// gerçek konuma yakınsarken imleç sürüklenmesin. Devreye girme tutuşundan (engageHold) kısa.
    private let warmup = 0.2
    private var acquiredAt = 0.0
    /// Warm-up boyunca ham örneklerin toplamı: filtre bunların ortalamasıyla başlar (tek gürültülü
    /// ilk örnekle değil), yoksa yavaş filtre başlangıç hatasından saniyelerce sürüklenir.
    private var warming = false
    private var warmSum = Point.zero, warmScaleSum = 0.0, warmCount = 0.0

    public init(config: Config) {
        self.config = config
        filter = OneEuroFilter2D(minCutoff: config.pointerMinCutoff, beta: config.pointerBeta, dCutoff: config.pointerDCutoff)
    }

    public mutating func reset() {
        primed = false; velocity = .zero; delta = .zero; predOffset = .zero; lastOutput = nil; pending = .zero; trackUntil = -.infinity
        filter.reset()
    }

    /// `palm`: `HandFeatures.palmCenter` (kamera uzayı). `handScale`: `HandFeatures.handScale`.
    /// Dönüş: yeni imleç hedefi, ekran uzayı (ekrana kırpılmamış; kabuk kırpar).
    /// Yeniden girişte (ilk örnek) göreli kipte `context.cursor` aynen döner.
    public mutating func update(palm: Point, handScale: Double, aspect: Double, time: Double, context: PointerContext) -> Point {
        filter.minCutoff = time < trackUntil ? max(config.pointerMinCutoff, config.pointerTrackCutoff) : config.pointerMinCutoff; filter.beta = config.pointerBeta; filter.dCutoff = config.pointerDCutoff
        filter.speedFloor = config.pointerSpeedFloor
        let p = Point(x: palm.x * aspect, y: palm.y)
        let dt = time - lastTime
        if primed, dt <= 0 {   // yinelenen/geri giden kare: eski delta/velocity ikinci kez sayılmaz
            delta = .zero; velocity = .zero
            return lastOutput ?? context.cursor
        }
        if !primed || dt > config.dropoutGrace {
            reset()
            primed = true; lastTime = time; acquiredAt = time; scaleLP = max(handScale, 1e-6)
            warming = true; warmSum = p; warmScaleSum = scaleLP; warmCount = 1
            filteredPalm = filter.filter(p, time: time, scale: scaleLP)
            let out = config.pointerMode == .absolute ? absolute(filteredPalm, aspect, context) : context.cursor
            lastOutput = out
            return out
        }
        lastTime = time
        if warming {
            warmSum.x += p.x; warmSum.y += p.y; warmScaleSum += max(handScale, 1e-6); warmCount += 1
            var base = context.cursor
            if let l = lastOutput, abs(l.x - base.x) < 1, abs(l.y - base.y) < 1 { base = l }
            filteredPalm = Point(x: warmSum.x / warmCount, y: warmSum.y / warmCount)
            if time - acquiredAt >= warmup {
                warming = false
                scaleLP = warmScaleSum / warmCount
                filter.reset()
                filter.filter(filteredPalm, time: time, scale: scaleLP)
                anchor = filteredPalm
            }
            delta = .zero; velocity = .zero; predOffset = .zero
            let out = config.pointerMode == .absolute ? absolute(filteredPalm, aspect, context) : base
            lastOutput = out
            return out
        }
        if handScale > 1e-6 { scaleLP += (1 - exp(-dt / scaleTau)) * (handScale - scaleLP) }

        // Alt piksel birikimi: kabuk imleci tam sayıya yuvarlasa da kendi kesirli konumumuzdan sürdür.
        var base = context.cursor
        if let l = lastOutput, abs(l.x - base.x) < 1, abs(l.y - base.y) < 1 { base = l }
        let prev = filteredPalm
        filteredPalm = filter.filter(p, time: time, scale: scaleLP)
        delta = Point(x: (filteredPalm.x - prev.x) / scaleLP, y: (filteredPalm.y - prev.y) / scaleLP)
        velocity = Point(x: filter.derivative.x / scaleLP, y: filter.derivative.y / scaleLP)
        // Backlash: yalnız çapanın hareketi imleci sürer (durağan titreme çapayı oynatmaz).
        let ox = filteredPalm.x - anchor.x, oy = filteredPalm.y - anchor.y
        let od = (ox * ox + oy * oy).squareRoot(), rad = config.pointerBacklash * scaleLP
        var cd = Point.zero
        if od > rad {
            let k = rad / od
            let na = Point(x: filteredPalm.x - ox * k, y: filteredPalm.y - oy * k)
            cd = Point(x: (na.x - anchor.x) / scaleLP, y: (na.y - anchor.y) / scaleLP)
            anchor = na
            trackUntil = time + config.pointerTrackHold
        }
        let speed = (velocity.x * velocity.x + velocity.y * velocity.y).squareRoot()

        // İleri tahmin: kalıcı ofset yok; ofsetin değişimi eklenir, hız sönünce ofset de söner.
        let off = Point(x: velocity.x * config.prediction, y: velocity.y * config.prediction)

        let out: Point
        if config.pointerMode == .absolute {
            out = absolute(Point(x: filteredPalm.x + off.x * scaleLP, y: filteredPalm.y + off.y * scaleLP), aspect, context)
        } else {
            do {
                // Gürültü tabanının altındaki hız kazancı yükseltmez (yoksa gürültü, yavaş harekette
                // kazancı şişirir ve fps'e bağlı sapma yaratır).
                let eff = max(speed - config.pointerSpeedFloor, 0)
                // Sigmoid, eff=0'da tam 0 olacak şekilde normalize: durağan/yavaş kazanç tam gainSlow.
                let s0 = 1 / (1 + exp(config.gainSteepness * config.gainMidSpeed))
                let s = (1 / (1 + exp(-config.gainSteepness * (eff - config.gainMidSpeed))) - s0) / (1 - s0)
                let gain = (config.gainSlow + (config.gainFast - config.gainSlow) * s) * config.pointerSpeed
                let dOff = Point(x: off.x - predOffset.x, y: off.y - predOffset.y)
                predOffset = off
                var mx = gain * (cd.x + dOff.x) + pending.x, my = gain * (cd.y + dOff.y) + pending.y
                // İmleç hız sınırı: kare başına sıçramayı sınırlar; fazlası kaybolmaz, sonraki karelere kalır.
                let cap = config.maxCursorSpeed * min(dt, 1.0 / 30)
                let m = (mx * mx + my * my).squareRoot()
                pending = .zero
                if m > cap {
                    let k = cap / m
                    pending = Point(x: mx * (1 - k), y: my * (1 - k))
                    mx *= k; my *= k
                }
                out = Point(x: base.x + mx, y: base.y + my)
            }
        }
        lastOutput = out
        return out
    }

    /// Kadrajın ortadaki `absoluteZone` oranı tüm ekrana eşlenir (kenar dışı kırpılır).
    private func absolute(_ f: Point, _ aspect: Double, _ c: PointerContext) -> Point {
        let z = max(config.absoluteZone, 1e-3)
        let nx = min(max(((f.x / aspect) - 0.5) / z + 0.5, 0), 1)
        let ny = min(max((f.y - 0.5) / z + 0.5, 0), 1)
        return Point(x: c.screen.x + nx * c.screen.width, y: c.screen.y + ny * c.screen.height)
    }
}
