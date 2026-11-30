// Created by Semih Silistre / https://ssilistre.dev
// Çekirdek ile kabuk arasındaki sözleşme. Bu dosyadaki tipler değişirse tüm modüller etkilenir.

/// Nokta. Kullanıldığı yere göre iki uzaydan birindedir:
/// - kamera uzayı: 0–1 normalize, sol-üst orijin, AYNALANMIŞ (kullanıcının sağ eli görüntünün sağında)
/// - ekran uzayı: global ekran noktaları (pt), sol-üst orijin (CGEvent koordinatları)
public struct Point: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public static let zero = Point(x: 0, y: 0)
}

public struct Rect: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// 21 el eklemi. `rawValue`, `HandObservation.points` dizisindeki indekstir.
public enum Joint: Int, CaseIterable, Sendable {
    case wrist = 0
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Chirality: String, Sendable, Codable { case left, right, unknown }

/// Tek elin tek karedeki gözlemi (kamera uzayı).
public struct HandObservation: Equatable, Sendable, Codable {
    public var chirality: Chirality
    /// 21 nokta, `Joint.rawValue` sırasıyla. Kamera uzayı.
    public var points: [Point]
    /// 21 güven değeri (0–1), aynı sırayla.
    public var confidences: [Double]
    public init(chirality: Chirality, points: [Point], confidences: [Double]) {
        self.chirality = chirality; self.points = points; self.confidences = confidences
    }
    public subscript(_ joint: Joint) -> Point { points[joint.rawValue] }
}

/// Bir kamera karesinin el verisi. Çekirdeğin tek girdisi.
public struct HandFrame: Equatable, Sendable, Codable {
    /// Karenin yakalanma anı, saniye, monoton saat. Çekirdek zamanı yalnız buradan okur.
    public var time: Double
    /// Görüntü genişlik/yükseklik oranı (ör. 16:9 için 1.777). Mesafe hesabında x bu oranla ölçeklenir.
    public var aspect: Double
    /// 0–2 el.
    public var hands: [HandObservation]
    public init(time: Double, aspect: Double, hands: [HandObservation]) {
        self.time = time; self.aspect = aspect; self.hands = hands
    }
}

/// Kabuğun her karede çekirdeğe verdiği ekran durumu (ekran uzayı).
public struct PointerContext: Equatable, Sendable {
    /// İmlecin şu anki hedef konumu.
    public var cursor: Point
    /// İmlecin bulunduğu ekranın sınırları.
    public var screen: Rect
    public init(cursor: Point, screen: Rect) { self.cursor = cursor; self.screen = screen }
}

public enum MouseButton: Sendable, Equatable { case left, right }

/// Fırlatılarak bırakılan pencereye uygulanacak komut.
public enum WindowCommand: Sendable, Equatable { case minimize, close, maximize }

/// Çekirdeğin çıktısı. Kabuk bunları sırayla uygular; karar vermez.
public enum Action: Equatable, Sendable {
    /// İmleç hedefi; kabuk ekran yenileme hızında yumuşakça yaklaşır (`CursorGlide`).
    case moveTo(Point)
    /// İmleci anında taşır (pinch öncesi konuma geri sarma).
    case warpTo(Point)
    /// `clickCount`: 1 tek, 2 çift tıklama.
    case mouseDown(MouseButton, clickCount: Int)
    case mouseUp(MouseButton, clickCount: Int)
    case scrollBegan
    /// Piksel cinsinden kaydırma, dokunmatik gibi: dy > 0 içerik aşağı, dx > 0 içerik sağa kayar
    /// (el aşağı giderse sayfa da aşağı gider).
    case scrollChanged(dx: Double, dy: Double)
    /// Bırakma hızı (px/sn); kabuk `ScrollMomentum` ile ataleti sürdürür.
    case scrollEnded(vx: Double, vy: Double)
    case zoomBegan
    /// Büyütme farkı; +0.02 = %2 yakınlaş.
    case zoomChanged(magnification: Double)
    case zoomEnded
    /// Verilen ekran noktasının altındaki pencereyi tut.
    case windowGrab(at: Point)
    /// Tutulan pencereyi ekran noktası cinsinden kaydır.
    case windowMove(dx: Double, dy: Double)
    /// Pencereyi bırak; fırlatıldıysa komutu uygula.
    case windowRelease(WindowCommand?)
}

/// HUD'da gösterilen el kipi.
public enum HandMode: String, Sendable, Equatable {
    case idle        // görülüyor, devrede değil
    case engaging    // açık avuç tutuluyor, devreye giriyor
    case pointing    // imleci sürüyor
    case pressing    // pinch kapalı, tıklama/sürükleme kararı bekliyor
    case dragging
    case scrolling
    case grabbing    // yumruk, pencere tutuluyor
    case zooming     // iki el pinch
}

public struct HandHUD: Equatable, Sendable {
    /// 21 nokta, kamera uzayı (filtrelenmiş).
    public var points: [Point]
    public var mode: HandMode
    /// Başparmak–işaret kapanma oranı: 0 açık, 1 kapalı.
    public var pinch: Double
    /// Devreye girme ilerlemesi 0–1 (`engaging` kipinde anlamlı).
    public var engageProgress: Double
    /// İmleci süren el mi.
    public var isPrimary: Bool
    public init(points: [Point], mode: HandMode, pinch: Double, engageProgress: Double, isPrimary: Bool) {
        self.points = points; self.mode = mode; self.pinch = pinch
        self.engageProgress = engageProgress; self.isPrimary = isPrimary
    }
}

public struct HUDState: Equatable, Sendable {
    public var hands: [HandHUD]
    /// El kadraj kenarına yaklaştı; izleme bozulmak üzere.
    public var edgeWarning: Bool
    public init(hands: [HandHUD] = [], edgeWarning: Bool = false) {
        self.hands = hands; self.edgeWarning = edgeWarning
    }
}

public struct EngineOutput: Equatable, Sendable {
    public var actions: [Action]
    public var hud: HUDState
    public init(actions: [Action] = [], hud: HUDState = HUDState()) {
        self.actions = actions; self.hud = hud
    }
}
