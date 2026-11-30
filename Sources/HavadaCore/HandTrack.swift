// Created by Semih Silistre / https://ssilistre.dev

import Foundation

enum PinchKind { case index, middle }

/// Karelerarası izlenen tek el. `chirality` güvenilmez olduğundan kimlik avuç konumundan gelir.
/// Pinch histerezisi (enter/exit) ve zaman onayı (`pinchConfirm`) burada yaşar.
struct HandTrack {
    let id: Int
    var mapper: PointerMapper
    var lastSeen: Double
    /// Bu kareden ÖNCEKİ görülme ile şimdiki zaman arası (eşleşmeden önce hesaplanır).
    var gap = 0.0
    var seen = false
    var features: HandFeatures?
    /// Avuç merkezi, en-boy düzeltmeli (eşleştirme ve zoom mesafesi için).
    var palm = Point.zero
    /// Avuç hızı (en-boy düzeltmeli, kadraj yüksekliği/sn); eşlemede konum öngörüsü için.
    var palmVelocity = Point.zero

    /// Devreye girme pozunun (işaret uzanmış + pinch açık) başladığı an.
    var engageSince: Double?
    var fistSince: Double?
    /// Yüzük + serçe kıvrık olduğu andan beri (yumruk ihtimali; onaylı yumruk `fistSince` ile).
    var fistLikeSince: Double?
    /// İşaret parmağı dokunma (tık) algılayıcısı.
    var tap = TapDetector()

    // Pinch
    var closed = false
    var kind: PinchKind?
    /// Son açılma ölçülmüş bir açılma mıydı (true) yoksa uç güveni uzun süre düşüp değer nötre düştüğü için mi (false).
    /// Ölçülmemiş açılma `pressing`'te tık/sağ tık üretmez.
    private(set) var releaseMeasured = true
    /// Bırakılmadan yeni pinch aranmaz (zoom/yumruk sonrası, kopma sonrası).
    var armed = true
    /// Kapalı pinch'in `pinchExit` üstüne çıktığı an (açılma onayı beklenirken).
    private(set) var openSince: Double?
    /// Pinch açılıyor (onay bekleniyor): sürükleme/kaydırma yeni başlamaz.
    var isReleasing: Bool { closed && openSince != nil }
    private var candidate: PinchKind?
    private var candidateSince = 0.0
    private var lastRef = (index: 0.0, middle: 0.0)
    private var lastExit = (index: 0.0, middle: 0.0)

    init(id: Int, config: Config, now: Double) {
        self.id = id
        mapper = PointerMapper(config: config)
        lastSeen = now
        lastRef = (now, now); lastExit = (now, now)
    }

    /// Pinch kapanmasının başladığı an: pinch mesafesinin son "açık" olduğu zaman.
    func closeStart(_ k: PinchKind, config: Config) -> Double {
        let ref = k == .index ? lastRef.index : lastRef.middle
        let ex = k == .index ? lastExit.index : lastExit.middle
        return max(ref, ex - config.maxCloseSpan)
    }

    func pinchMeasured(_ k: PinchKind) -> Bool {
        guard let f = features else { return false }
        return k == .index ? f.pinchIndexMeasured : f.pinchMiddleMeasured
    }

    func pinchDistance(_ k: PinchKind) -> Double {
        guard let f = features else { return .infinity }
        return k == .index ? f.pinchIndex : f.pinchMiddle
    }

    /// `allow`: yeni pinch adayı aranabilir mi (durum ve yumruk/engel koşulları dışarıdan).
    mutating func updatePinch(now: Double, config c: Config, allow: Bool) {
        guard let f = features, seen else { return }
        let dI = f.pinchIndex, dM = f.pinchMiddle
        if dI >= c.pinchCloseRef { lastRef.index = now }
        if dM >= c.pinchCloseRef { lastRef.middle = now }
        if dI >= c.pinchExit { lastExit.index = now }
        if dM >= c.pinchExit { lastExit.middle = now }

        if closed {
            // Açılma, mesafe `pinchExit` üstünde `pinchReleaseConfirm` sn kalınca onaylanır (gerçek pinch'te tek karelik açılma sıçramaları var).
            if let k = kind, pinchDistance(k) > c.pinchExit {
                let since = openSince ?? now
                openSince = since
                if now - since >= c.pinchReleaseConfirm { releaseMeasured = pinchMeasured(k); closed = false; kind = nil; armed = true; openSince = nil }
            } else { openSince = nil }
            return
        }
        if !armed {
            // Yeniden kurulma ÖLÇÜLMÜŞ açık pinch ister (nötr/tutulan değer pinch'in açıldığını kanıtlamaz).
            if dI > c.pinchExit && dM > c.pinchExit && f.pinchIndexMeasured && f.pinchMiddleMeasured { armed = true }
            candidate = nil
            return
        }
        guard allow else { candidate = nil; return }
        if let k = candidate, pinchDistance(k) >= c.pinchEnter { candidate = nil }
        // Kapanma yalnız ÖLÇÜLMÜŞ (güvenilir uç) mesafeyle başlar ve onaylanır; tutulan/nötr değer pinch başlatmaz.
        if candidate == nil {
            let cI = f.pinchIndexMeasured && dI < c.pinchEnter, cM = f.pinchMiddleMeasured && dM < c.pinchEnter
            if cI || cM { candidate = cI && (!cM || dI <= dM) ? .index : .middle; candidateSince = now }
        }
        if let k = candidate, now - candidateSince >= c.pinchConfirm {
            if pinchMeasured(k) { closed = true; kind = k; releaseMeasured = true }
            candidate = nil
        }
    }

    /// Pinch durumunu bırakma beklemeye alır (iptal / zoom sonrası).
    mutating func latchPinch() { openSince = nil; closed = false; kind = nil; candidate = nil; armed = false }
}

/// İşaret parmağı dokunması: `tapPoint` (işaret ucunun MCP merkezine göre konumu / ölçek) kısa pencerede (`tapWindow`) eski
/// bir örneğinden `tapDrop` kadar hızla sapıp (dip) kısa sürede (`tapMaxDuration`) tabana dönerse tık. Sapmanın YÖNÜ önemsizdir
/// (el ters de olsa, parmak yana da inse çalışır). Yavaş taban kayması dip değildir; dönmeyen dip (kıvrılıp kalma) tık değildir.
/// Sabit boyutlu halka tampon: kare başına ayırma yok.
struct TapDetector {
    enum Result: Equatable { case none, dip, tap(start: Double), aborted }

    private static let capacity = 12
    private var times = [Double](repeating: 0, count: capacity)
    private var xs = [Double](repeating: 0, count: capacity)
    private var ys = [Double](repeating: 0, count: capacity)
    private var head = 0, count = 0
    /// Dip sürüyor (imleç dondurulur).
    private(set) var inDip = false
    private var start = 0.0, base = Point.zero, maxDev = 0.0, maxSpeed = 0.0
    /// Tık verildikten sonra dönüşün kalanı: yeni dip, ancak sinyal tabana en çok yaklaştığı noktadan (`closest`) tabandan
    /// UZAKLAŞARAK `tapDrop` sapınca başlar. Yön bağımsız sinyalde dönüşün kalanı da bir sapmadır; tabana doğru hareket dip değildir.
    private var returning: (base: Point, closest: Point, closestTime: Double, until: Double)?
    mutating func reset() { count = 0; inDip = false; returning = nil }

    private mutating func push(_ time: Double, _ p: Point) {
        times[head] = time; xs[head] = p.x; ys[head] = p.y
        head = (head + 1) % Self.capacity; count = min(count + 1, Self.capacity)
    }

    private mutating func restart(_ time: Double, _ p: Point) {
        inDip = false; count = 1; head = 1 % Self.capacity
        times[0] = time; xs[0] = p.x; ys[0] = p.y
    }

    /// `speed`: el hızı (el birimi/sn). Dönüş `.tap(start:)` dönüş anındadır; `start` dibin başladığı (taban örneği) andır.
    mutating func feed(time: Double, point p: Point, speed: Double, config c: Config) -> Result {
        if !inDip {
            // El hızlı hareket ederken parmak oynaması dokunma değil: dibe hiç girilmez (imleç donmaz).
            guard speed <= c.tapMaxHandSpeed else { returning = nil; push(time, p); return .none }
            if var r = returning {
                if time > r.until { returning = nil }
                else {
                    if hypot(p.x - r.base.x, p.y - r.base.y) < hypot(r.closest.x - r.base.x, r.closest.y - r.base.y) {
                        r.closest = p; r.closestTime = time; returning = r
                    }
                    let away = hypot(p.x - r.base.x, p.y - r.base.y) > hypot(r.closest.x - r.base.x, r.closest.y - r.base.y)
                    if away && hypot(p.x - r.closest.x, p.y - r.closest.y) >= c.tapDrop {
                        inDip = true; start = r.closestTime; base = r.closest; maxDev = hypot(p.x - r.closest.x, p.y - r.closest.y); maxSpeed = speed
                        returning = nil
                        return .dip
                    }
                    return .none
                }
            }
            // Taban: penceredeki, şimdiki konumdan en uzak eski örnek.
            var far = -1, farDist = 0.0
            for i in 0..<count where time - times[i] <= c.tapWindow {
                let dd = hypot(p.x - xs[i], p.y - ys[i])
                if dd > farDist || far < 0 { far = i; farDist = dd }
            }
            // Sapma son iki örneğin ortalamasından ölçülür: tek karelik gürültü sıçraması dokunma sayılmaz.
            let last = (head + Self.capacity - 1) % Self.capacity
            let avg = count > 0 && time - times[last] <= c.tapWindow
                ? Point(x: (p.x + xs[last]) / 2, y: (p.y + ys[last]) / 2) : p
            let dev = far >= 0 ? hypot(avg.x - xs[far], avg.y - ys[far]) : 0
            let baseTime = far >= 0 ? times[far] : time, bp = far >= 0 ? Point(x: xs[far], y: ys[far]) : p
            push(time, p)
            if far >= 0 && dev >= c.tapDrop {
                inDip = true; start = baseTime; base = bp; maxDev = dev; maxSpeed = speed
                return .dip
            }
            return .none
        }
        let dev = hypot(p.x - base.x, p.y - base.y)
        maxDev = max(maxDev, dev); maxSpeed = max(maxSpeed, speed)
        if speed > c.tapMaxHandSpeed { restart(time, p); return .aborted }
        if time - start > c.tapMaxDuration { restart(time, p); return .aborted }
        if dev <= (1 - c.tapReturnFraction) * maxDev {
            let fast = maxSpeed > c.tapMaxHandSpeed, s = start
            restart(time, p)
            // Derinlik şartı: eşiği ucu ucuna aşan sapma (gürültü, kalan dönüş, pinch hazırlığı) tık değildir.
            if fast || maxDev < c.tapMinDepth { return .aborted }
            returning = (base, p, time, time + c.tapMaxDuration)
            return .tap(start: s)
        }
        return .dip
    }
}
