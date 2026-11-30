// Created by Semih Silistre / https://ssilistre.dev
// Kare → eylem boru hattı. Yakalama kuyruğunda, kare başına: tespit → imleç bağlamı → motor → (denetim etkinse) enjeksiyon.
//
// İş parçacığı modeli:
// - `onFrame` yalnız yakalama kuyruğunda koşar; ana iş parçacığını BEKLEMEZ (main.sync yok). HUD için "yalnız en son
//   durum" yuvası yazılır, ana kuyruğa en çok bir bekleyen güncelleme eklenir.
// - Motor (iş parçacığı güvenli değil) `engineLock` ile korunur: kare işleme yakalama kuyruğunda, reset ise
//   duraklatma/çıkış/sinyal yollarında (kamera durduktan sonra ya da çıkışta). Kilit süresi kare başına mikro-ms.
// - Erişilebilirlik izni yokken `injector.perform` hiç çağrılmaz (önizleme kipi).
import AVFoundation
import CoreMedia
import Foundation
import HavadaCore
import os

/// Tanılama günlüğü: `log show --predicate 'subsystem == "dev.ssilistre.havada" AND category == "tani"'`.
/// Değerler `.public` (yoksa `<private>` görünür). `.notice` düzeyi: `--info` gerekmez. Yalnız değişimde ve 2 sn'de bir yazılır.
enum Tani {
    static let log = Logger(subsystem: "dev.ssilistre.havada", category: "tani")
    static func yaz(_ s: String) { log.notice("\(s, privacy: .public)") }

    /// Sürekli akan eylemler (imleç, kaydırma/zoom değişimi, pencere taşıma) için nil; ayrık olaylar için kısa metin.
    static func olay(_ a: Action) -> String? {
        switch a {
        case .moveTo, .warpTo, .scrollChanged, .zoomChanged, .windowMove: return nil
        case .mouseDown(let b, let c): return "mouseDown \(b) \(c)"
        case .mouseUp(let b, let c): return "mouseUp \(b) \(c)"
        case .scrollBegan: return "scrollBegan"
        case .scrollEnded(let vx, let vy): return String(format: "scrollEnded vx=%.0f vy=%.0f", vx, vy)
        case .zoomBegan: return "zoomBegan"
        case .zoomEnded: return "zoomEnded"
        case .windowGrab(let p): return String(format: "windowGrab x=%.0f y=%.0f", p.x, p.y)
        case .windowRelease(let c): return "windowRelease " + (c.map { "\($0)" } ?? "yok")
        }
    }

    static func primaryMode(_ h: HUDState) -> String {
        h.hands.first(where: { $0.isPrimary })?.mode.rawValue ?? "yok"
    }
}

struct PipelineSnapshot {
    var hud: HUDState
    var aspect: Double
    var fps: Double
    var detectMs: Double
    var latencyMs: Double
    var camera: String
}

final class Pipeline: @unchecked Sendable {
    private struct Shared {
        var running = false
        var accessibility = false
        var pendingMode: PointerMode?
        var pendingSpeed: Double?
        var pendingThrow: Bool?
        var throwOn = false               // yalnız günlük için
        var camera = ""
        var lastFrame = 0.0     // son karenin host zamanı (bekçi için)
        var stalled = false     // bekçi bu kesintide zaten tetiklendi
        var aspect = 16.0 / 9.0
        var mode = PointerMode.relative   // yalnız günlük için
        var speed = 1.0                   // yalnız günlük için
    }

    /// Ana iş parçacığında çağrılır (HUD yuvası boşalınca).
    var onSnapshot: ((PipelineSnapshot) -> Void)?
    /// Kamera hatası/çıkarılma (herhangi bir iş parçacığında).
    var onFailure: ((String) -> Void)? { didSet { camera.onFailure = onFailure } }
    let recorder = Recorder()

    /// Kamera başlat/durdur işleri ana iş parçacığını bloke etmesin diye seri kuyruk.
    private let control = DispatchQueue(label: "havada.control", qos: .userInitiated)
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let slot = OSAllocatedUnfairLock<PipelineSnapshot?>(initialState: nil)
    private let engineLock = NSLock()
    private let watchdogQueue = DispatchQueue(label: "havada.watchdog", qos: .userInitiated)
    private var watchdog: DispatchSourceTimer?

    private let config = Config()
    private let camera = CameraCapture()
    private let detector: HandDetector
    private let injector: InputInjector
    private let engine: GestureEngine

    // --- yalnız yakalama kuyruğu ---
    private var lastTime = 0.0
    private var dtAvg = 0.0, detAvg = 0.0, latAvg = 0.0
    // Tanılama sayaçları (2 sn'lik pencere, kare zamanına göre)
    private var winStart = 0.0
    private var winFrames = 0, winHands = 0, winValid = 0, winEdge = 0, winScaleN = 0
    private var winScale = 0.0
    private var lastMode = "yok"

    init() {
        detector = HandDetector(config: config)
        injector = InputInjector(config: config)
        engine = GestureEngine(config: config)
        camera.onFrame = { [unowned self] pb, t in handle(pb, t) }
        startWatchdog()
    }

    /// Kare akışı bekçisi: çalışırken 0.5 sn kare gelmezse (kamera düştü) bir kez bırakır ve boş HUD yayımlar.
    /// Kare gelince yeniden kurulur (`handle` içinde `stalled = false`). Kilit sırası: engineLock yalnız resetAndRelease içinde.
    private func startWatchdog() {
        let t = DispatchSource.makeTimerSource(queue: watchdogQueue)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Self.hostNow()
            let trip = shared.withLock { s -> Double? in
                guard s.running, !s.stalled, now - s.lastFrame > 0.5 else { return nil }
                s.stalled = true
                return s.aspect
            }
            guard let aspect = trip else { return }
            Tani.yaz("bekci kare=yok sure>0.5s")
            resetAndRelease("bekci")
            let cam = shared.withLock { $0.camera }
            publish(PipelineSnapshot(hud: HUDState(), aspect: aspect, fps: 0, detectMs: 0, latencyMs: 0, camera: cam))
        }
        t.resume()
        watchdog = t
    }

    // MARK: Ayarlar (her iş parçacığından)

    func setPointerMode(_ m: PointerMode) { shared.withLock { $0.pendingMode = m; $0.mode = m } }
    func setThrow(_ on: Bool) { shared.withLock { $0.pendingThrow = on; $0.throwOn = on } }
    func setPointerSpeed(_ v: Double) { shared.withLock { $0.pendingSpeed = v; $0.speed = v } }
    func setZoomStyle(_ z: ZoomStyle) { injector.zoomStyle = z }

    /// İzin durumu. Kaybedilirse basılı her şey bırakılır; kazanılırsa denetim kendiliğinden açılır.
    func setAccessibility(_ granted: Bool) {
        let was = shared.withLock { s -> Bool in let w = s.accessibility; s.accessibility = granted; return w }
        if was != granted { Tani.yaz("erisilebilirlik \(granted ? "verildi" : "verilmedi")") }
        if was && !granted { resetAndRelease("erisilebilirlik_kayip") }
    }

    // MARK: Yaşam döngüsü

    func startAsync(deviceID: String?, completion: @escaping @Sendable (Error?) -> Void) {
        control.async { [self] in
            shared.withLock { $0.running = true; $0.stalled = false; $0.lastFrame = Self.hostNow() }
            injector.start()
            do {
                try camera.start(deviceID: deviceID)
                shared.withLock { $0.camera = camera.activeDescription }
                logStart()
                completion(nil)
            } catch {
                shared.withLock { $0.running = false }
                injector.stop()
                completion(error)
            }
        }
    }

    /// Duraklatma: önce kare işleme hemen kesilir (senkron), sonra sırayla: motor reset, releaseAll, kamera durur.
    func stopAsync(completion: @escaping @Sendable () -> Void) {
        shared.withLock { $0.running = false }
        control.async { [self] in
            teardown()
            completion()
        }
    }

    /// Çıkış / sinyal / uyku yolu: bloke etmeden önce her şey bırakılır. Çift çağrı güvenli.
    func shutdown() {
        shared.withLock { $0.running = false }
        resetAndRelease("kapanis")
        control.sync { teardown() }
        recorder.stop()
    }

    private func teardown() {
        shared.withLock { $0.running = false }
        resetAndRelease("durdur")
        camera.stop()
        injector.stop()
    }

    /// Motor durumunu sıfırlar, kapanış eylemlerini uygular, basılı her şeyi bırakır.
    private func resetAndRelease(_ why: String) {
        engineLock.lock()
        let actions = engine.reset()
        Tani.yaz("reset neden=\(why) eylem=\(actions.count)")
        if shared.withLock({ $0.accessibility }) { injector.perform(actions) }
        injector.releaseAll()
        engineLock.unlock()
    }

    /// Başlangıç satırı (kamera açılınca; her yeniden başlatmada). Kontrol kuyruğunda koşar.
    private func logStart() {
        let s = shared.withLock { ($0.camera, $0.mode, $0.speed, $0.throwOn) }
        let scr = injector.pointerContext().screen
        Tani.yaz(String(format: "basla kamera=%@ izin_kamera=%@ izin_erisilebilirlik=%@ imlec=%@ hiz=%.2f zoom=%@ firlatma=%d ekran=%.0fx%.0f",
                        s.0, Permissions.cameraGranted ? "verildi" : "verilmedi",
                        Permissions.accessibilityGranted ? "verildi" : "verilmedi",
                        s.1.rawValue, s.2, injector.zoomStyle == .magnify ? "magnify" : "commandScroll", s.3 ? 1 : 0,
                        scr.width, scr.height))
        lastMode = "yok"; winStart = 0
        winFrames = 0; winHands = 0; winValid = 0; winEdge = 0; winScaleN = 0; winScale = 0
    }

    /// Kare yolunda tanılama: sayaç artır; olay/kip değişimi ve 2 sn'de bir özet yaz (yakalama kuyruğu).
    private func diagnose(_ frame: HandFrame, _ out: EngineOutput, fps: Double, detectMs: Double, latencyMs: Double) {
        for a in out.actions { if let e = Tani.olay(a) { Tani.yaz("olay \(e)") } }
        let mode = Tani.primaryMode(out.hud)
        if mode != lastMode { Tani.yaz("kip \(lastMode)->\(mode)"); lastMode = mode }

        if winStart == 0 { winStart = frame.time }
        winFrames += 1
        if !frame.hands.isEmpty { winHands += 1 }
        if out.hud.edgeWarning { winEdge += 1 }
        for h in frame.hands {
            let f = HandFeatures(h, aspect: frame.aspect, config: config)
            if f.isValid { winValid += 1; winScale += f.handScale; winScaleN += 1; break }
        }
        guard frame.time - winStart >= 2 else { return }
        Tani.yaz(String(format: "ozet fps=%.0f tespit=%.1fms gecikme=%.1fms kare=%d el=%d gecerli=%d kip=%@ kenar=%d olcek=%.3f",
                        fps, detectMs, latencyMs, winFrames, winHands, winValid, mode, winEdge,
                        winScaleN > 0 ? winScale / Double(winScaleN) : 0))
        winStart = frame.time
        winFrames = 0; winHands = 0; winValid = 0; winEdge = 0; winScaleN = 0; winScale = 0
    }

    // MARK: Kare yolu (yakalama kuyruğu)

    private func handle(_ pb: CVPixelBuffer, _ time: Double) {
        let t0 = Self.hostNow()
        guard shared.withLock({ s -> Bool in
            guard s.running else { return false }
            s.lastFrame = t0; s.stalled = false; return true
        }) else { return }
        let frame = detector.detect(pixelBuffer: pb, time: time)
        let t1 = Self.hostNow()
        recorder.write(frame)
        let context = injector.pointerContext()

        engineLock.lock()
        let g = shared.withLock { s -> (run: Bool, control: Bool, mode: PointerMode?, speed: Double?, thr: Bool?, cam: String) in
            let m = s.pendingMode; s.pendingMode = nil
            let v = s.pendingSpeed; s.pendingSpeed = nil
            let t = s.pendingThrow; s.pendingThrow = nil
            return (s.running, s.running && s.accessibility, m, v, t, s.camera)
        }
        guard g.run else { engineLock.unlock(); return }
        if let m = g.mode { engine.config.pointerMode = m }
        if let v = g.speed { engine.config.pointerSpeed = v }
        if let t = g.thr { engine.config.throwEnabled = t }
        shared.withLock { $0.aspect = frame.aspect }
        let out = engine.process(frame, context: context)
        if g.control { injector.perform(out.actions) }
        engineLock.unlock()

        let t2 = Self.hostNow()
        if lastTime > 0, time - lastTime > 0, time - lastTime < 0.5 {
            dtAvg = Self.ema(dtAvg, time - lastTime)
        }
        lastTime = time
        detAvg = Self.ema(detAvg, (t1 - t0) * 1000)
        latAvg = Self.ema(latAvg, (t2 - time) * 1000)
        let fps = dtAvg > 0 ? 1 / dtAvg : 0
        diagnose(frame, out, fps: fps, detectMs: detAvg, latencyMs: latAvg)
        publish(PipelineSnapshot(hud: out.hud, aspect: frame.aspect, fps: fps,
                                 detectMs: detAvg, latencyMs: latAvg, camera: g.cam))
    }

    /// "Yalnız en son durum": yuva doluysa üzerine yazılır, yeni ana kuyruk işi eklenmez.
    private func publish(_ s: PipelineSnapshot) {
        let wasEmpty = slot.withLock { v -> Bool in let e = v == nil; v = s; return e }
        guard wasEmpty else { return }
        DispatchQueue.main.async { [self] in
            if let s = slot.withLock({ v -> PipelineSnapshot? in let x = v; v = nil; return x }) { onSnapshot?(s) }
        }
    }

    private static func ema(_ avg: Double, _ x: Double) -> Double { avg == 0 ? x : avg * 0.9 + x * 0.1 }

    /// `frame.time` ile aynı taban: AVCapture PTS'i host saatindedir.
    private static func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
}
