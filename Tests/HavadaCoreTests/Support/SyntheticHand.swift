import Foundation
@testable import HavadaCore

/// Tohumlu, deterministik rastgelelik (SplitMix64). `Foundation` rastgeleliği kullanılmaz.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// [0, 1)
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// Standart normal (Box–Muller).
    mutating func gaussian() -> Double {
        let u1 = max(uniform(), 1e-12), u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

/// Zaman damgalı sentetik kare (test yörüngesi elemanı).
typealias SyntheticFrame = HandFrame

/// Sentetik el üretici. Anatomi "el birimi"nde kurulur (wrist→middleMCP = 1), sonra
/// `scale` (kadraj yüksekliği biriminde) ile kamera uzayına yerleştirilir; böylece
/// `HandFeatures.handScale` tam `scale` çıkar (bileşik ölçekte MCP çizgisi 0.77, orta parmak zinciri 0.96 → katsayılarla ≤1: baskın üye bilektir). Kamera uzayı: 0–1, sol-üst orijin, x aspect'e bölünür.
enum SyntheticHand {
    enum Pose: Equatable {
        case openPalm
        /// 0 açık … 1 kapalı (başparmak ucu–işaret ucu).
        case indexPinch(Double)
        /// 0 açık … 1 kapalı (başparmak ucu–orta parmak ucu).
        case middlePinch(Double)
        case fist
        /// İşaret parmağı uzanmış, diğerleri kıvrık.
        case pointing
        /// İşaret pinch'i (0 açık … 1 kapalı) + yüzük/serçe kıvrımı (0 açık … 1 tam kıvrık) bağımsız; orta parmak açık.
        case indexPinchRL(pinch: Double, ringLittle: Double)
        /// İşaret pozu, işaret parmağı 0 (uzanmış) … 1 (dokunuş dibi: parmak düz kalıp %33 kısalır; ucun MCP merkezine göre konumu ≈0.29 el birimi sapar,
        /// gerçek dokunuşlar 0.3–0.65 (K1)); diğerleri kıvrık.
        case pointingDip(Double)
        /// İşaret pozunda pinch: işaret ucu başparmağa değer (0 açık … 1 kapalı), orta/yüzük/serçe kıvrık.
        case pointingPinch(Double)
        /// Rahat el: dört parmak uzanmış, başparmak işaret ve orta uçlarına ≈0.25 el biriminde yakın (pinch ≈0.25 / 0.25).
        case relaxed
    }

    /// Gürültüsüz el. Elin `HandFeatures.palmCenter`ı tam `center` olur: poz kıvrımı avuç noktalarını (4 MCP)
    /// oynatmadığı için merkez poza rağmen sabit kalır (gerçekçi el modeli değil).
    static func observation(
        center: Point, scale: Double, pose: Pose, aspect: Double, chirality: Chirality = .right
    ) -> HandObservation {
        let local = localJoints(pose: pose, mirror: chirality == .left)
        // palm merkezi (yerel): 4 MCP ortalaması (bilek dahil değil: `HandFeatures.palmCenter` bileksizdir).
        let pj: [Joint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let pc = (x: pj.map { local[$0.rawValue].x }.reduce(0, +) / 4, y: pj.map { local[$0.rawValue].y }.reduce(0, +) / 4)
        let pts = local.map { l in
            Point(x: center.x + (l.x - pc.x) * scale / aspect, y: center.y - (l.y - pc.y) * scale)
        }
        return HandObservation(chirality: chirality, points: pts, confidences: Array(repeating: 0.95, count: 21))
    }

    /// Yerel anatomi: x sağ, y yukarı, el birimi. Başparmak x<0 tarafında (mirror ile ters).
    static func localJoints(pose: Pose, mirror: Bool) -> [(x: Double, y: Double)] {
        // Parmak: (MCP x, MCP y, segment uzunlukları, açılma eğimi)
        let fingers: [(x: Double, y: Double, seg: [Double], splay: Double)] = [
            (-0.26, 0.97, [0.42, 0.26, 0.20], -0.10),   // index
            (0.00, 1.00, [0.46, 0.28, 0.22], 0.00),     // middle
            (0.25, 0.95, [0.42, 0.26, 0.20], 0.08),     // ring
            (0.48, 0.85, [0.32, 0.20, 0.17], 0.16),     // little
        ]
        var curls = [0.0, 0.0, 0.0, 0.0]
        var shorten = [0.0, 0.0, 0.0, 0.0]   // kameraya doğru kısalma: parmak düz kalır, MCP'den uca uzunluk (1 - shorten) katına iner
        var thumbK = 0.0           // başparmağın hedefe yaklaşma oranı
        var thumbTarget = 0        // 0 index, 1 middle, -1 yumruk
        switch pose {
        case .openPalm: break
        case .indexPinch(let k): curls[0] = 0.35 * k; thumbK = k; thumbTarget = 0
        case .middlePinch(let k): curls[1] = 0.35 * k; thumbK = k; thumbTarget = 1
        case .fist: curls = [1, 1, 1, 1]; thumbK = 1; thumbTarget = -1
        case .pointing: curls = [0, 1, 1, 1]; thumbK = 1; thumbTarget = -3
        case .indexPinchRL(let k, let rl): curls = [0.35 * k, 0, rl, rl]; thumbK = k; thumbTarget = 0
        case .pointingDip(let k): curls = [0, 1, 1, 1]; shorten[0] = 0.33 * k; thumbK = 1; thumbTarget = -3
        case .pointingPinch(let k): curls = [0.65 * k, 1, 1, 1]; thumbK = k; thumbTarget = 0
        case .relaxed: thumbK = 1; thumbTarget = -2
        }
        // Parmak eklemleri (düzlem izdüşümü): segment açısı birikimli, projeksiyon cos ile kısalır.
        let bend = [80.0, 100.0, 70.0].map { $0 * Double.pi / 180 }
        var pos = [Int: (x: Double, y: Double)]()
        var fingerTips = [(x: Double, y: Double)](repeating: (0, 0), count: 4)
        for (i, f) in fingers.enumerated() {
            var x = f.x, y = f.y
            var ang = 0.0
            let base = 5 + i * 4
            pos[base] = (x, y)
            for s in 0..<3 {
                ang += curls[i] * bend[s]
                x += f.seg[s] * (1 - shorten[i]) * f.splay * cos(ang)
                y += f.seg[s] * (1 - shorten[i]) * cos(ang)
                pos[base + 1 + s] = (x, y)
            }
            fingerTips[i] = (x, y)
        }
        // Başparmak (açık): CMC, MP, IP, tip.
        let open: [(x: Double, y: Double)] = [(-0.35, 0.25), (-0.60, 0.50), (-0.80, 0.70), (-0.95, 0.85)]
        let tgt: (x: Double, y: Double)
        switch thumbTarget {
        case 0: tgt = fingerTips[0]
        case 1: tgt = fingerTips[1]
        case -3: tgt = (-0.55, 0.30)     // işaret pozu: başparmak yanda, orta/işaret uçlarından uzak (pinchMiddle ≈0.7, gerçek kayıtta 0.6–0.8)
        case -2: tgt = (-0.122, 1.74)   // rahat el: işaret ucuna ≈0.25, orta ucuna ≈0.25
        default: tgt = (0.10, 0.55)   // yumruk/işaret: başparmak avuç önüne yatar
        }
        for j in 0..<4 {
            // Uca doğru daha çok hareket: CMC sabit, tip tam hedefe.
            let w = thumbK * Double(j) / 3
            let o = open[j]
            pos[1 + j] = (o.x + (tgt.x - o.x) * w, o.y + (tgt.y - o.y) * w)
        }
        pos[0] = (0, 0)
        return (0..<21).map { i in
            let p = pos[i]!
            return (mirror ? -p.x : p.x, p.y)
        }
    }

    /// Eklem başına gürültü SD'si (normalize kamera uzayı, her iki eksen). Varyansın yarısı tüm ele ortak.
    static func addNoise(_ obs: HandObservation, sd: Double, rng: inout SplitMix64) -> HandObservation {
        guard sd > 0 else { return obs }
        let k = (0.5).squareRoot() * sd
        let common = Point(x: rng.gaussian() * k, y: rng.gaussian() * k)
        var o = obs
        for i in o.points.indices {
            o.points[i].x += common.x + rng.gaussian() * k
            o.points[i].y += common.y + rng.gaussian() * k
        }
        return o
    }

    /// Yörünge kurucu. `center(t)` ve `scale(t)` saniye cinsinden. Kare düşürme: her kare `dropRate`
    /// olasılıkla atılır (zaman damgası korunur, kare listede olmaz).
    static func trajectory(
        duration: Double, fps: Double, aspect: Double = 16.0 / 9.0,
        pose: (Double) -> Pose = { _ in .openPalm },
        center: (Double) -> Point, scale: (Double) -> Double,
        noiseSD: Double = 0, dropRate: Double = 0, seed: UInt64 = 1, chirality: Chirality = .right,
        startTime: Double = 0
    ) -> [HandFrame] {
        var rng = SplitMix64(seed: seed)
        var frames = [HandFrame]()
        let n = Int((duration * fps).rounded(.down))
        for i in 0...n {
            let t = Double(i) / fps
            // Rastgele sırası kare düşse de sabit kalsın diye önce gürültü çekilir.
            let noisy = addNoise(
                observation(center: center(t), scale: scale(t), pose: pose(t), aspect: aspect, chirality: chirality),
                sd: noiseSD, rng: &rng)
            if dropRate > 0, rng.uniform() < dropRate { continue }
            frames.append(HandFrame(time: startTime + t, aspect: aspect, hands: [noisy]))
        }
        return frames
    }

    /// Minimum-jerk yer değiştirme profili 0…1 (insan uzanma hareketi modeli).
    static func minJerk(_ u: Double) -> Double {
        let x = min(max(u, 0), 1)
        return 10 * pow(x, 3) - 15 * pow(x, 4) + 6 * pow(x, 5)
    }
}

// MARK: - Pozlar arası geçiş ve çok elli yörünge (ekleme)

extension SyntheticHand {
    /// İki poz arası doğrusal geçiş: k=0 → a, k=1 → b.
    struct Mix {
        var a: Pose, b: Pose, k: Double
        init(_ p: Pose) { a = p; b = p; k = 0 }
        init(from a: Pose, to b: Pose, _ k: Double) { self.a = a; self.b = b; self.k = min(max(k, 0), 1) }
    }

    /// Tek elin zamana bağlı tanımı.
    struct Spec {
        var center: (Double) -> Point
        var scale: (Double) -> Double = { _ in 0.18 }
        var pose: (Double) -> Mix = { _ in Mix(.openPalm) }
        /// false ise el o karede görünmez (kare listede kalır, `hands` boş/eksik).
        var present: (Double) -> Bool = { _ in true }
    }

    static func observation(center: Point, scale: Double, mix: Mix, aspect: Double) -> HandObservation {
        guard mix.k > 0, mix.a != mix.b else { return observation(center: center, scale: scale, pose: mix.a, aspect: aspect) }
        let la = localJoints(pose: mix.a, mirror: false), lb = localJoints(pose: mix.b, mirror: false)
        let local = zip(la, lb).map { (x: $0.x + ($1.x - $0.x) * mix.k, y: $0.y + ($1.y - $0.y) * mix.k) }
        let pj: [Joint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let pc = (x: pj.map { local[$0.rawValue].x }.reduce(0, +) / 4, y: pj.map { local[$0.rawValue].y }.reduce(0, +) / 4)
        let pts = local.map { l in
            Point(x: center.x + (l.x - pc.x) * scale / aspect, y: center.y - (l.y - pc.y) * scale)
        }
        return HandObservation(chirality: .right, points: pts, confidences: Array(repeating: 0.95, count: 21))
    }

    /// 0–2 elli kare dizisi. Gürültü her el için ayrı çekilir; kare sayısı `duration * fps`.
    static func frames(duration: Double, fps: Double, aspect: Double = 16.0 / 9.0, noiseSD: Double = 0,
                       seed: UInt64 = 1, hands: [Spec]) -> [HandFrame] {
        var rng = SplitMix64(seed: seed)
        var out = [HandFrame]()
        for i in 0...Int((duration * fps).rounded(.down)) {
            let t = Double(i) / fps
            var obs = [HandObservation]()
            for h in hands {
                let o = addNoise(observation(center: h.center(t), scale: h.scale(t), mix: h.pose(t), aspect: aspect),
                                 sd: noiseSD, rng: &rng)
                if h.present(t) { obs.append(o) }
            }
            out.append(HandFrame(time: t, aspect: aspect, hands: obs))
        }
        return out
    }
}
