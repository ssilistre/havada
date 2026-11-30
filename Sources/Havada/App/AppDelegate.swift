// Created by Semih Silistre / https://ssilistre.dev
// Uygulama yaşam döngüsü: izin akışı, duraklat/sürdür, menü eylemleri, güvenlik ağı (çıkış, sinyal, uyku).
import AppKit
import AVFoundation
import HavadaCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let pipeline = Pipeline()
    private let hud = HUDController()
    private var menuBar: MenuBar!
    private var hotkey: Hotkey?
    private var pollTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    private(set) var paused = false
    /// Menüde ve HUD durum satırında görünen hata/uyarı (kamera hatası, kayıt hatası...).
    private(set) var notice: String?
    private var starting = false
    private var up = false
    /// Her başlat/durdur isteğinde artar; eski kuşağın `started` sonucu yok sayılır.
    private var epoch = 0
    private var lastAspect: CGFloat = 16.0 / 9.0
    private var diagnostics = Settings.diagnostics

    var recorder: Recorder { pipeline.recorder }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBar(app: self)
        hotkey = Hotkey { [weak self] in MainActor.assumeIsolated { self?.togglePause() } }

        pipeline.setPointerMode(Settings.pointerMode)
        pipeline.setPointerSpeed(Settings.pointerSpeed)
        pipeline.setZoomStyle(Settings.zoomStyle)
        pipeline.setThrow(Settings.throwEnabled)
        hud.ghostStyle = Settings.ghostStyle
        pipeline.setAccessibility(Permissions.accessibilityGranted)
        pipeline.onFailure = { [weak self] why in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.cameraFailed(why) } }
        }
        pipeline.onSnapshot = { [weak self] s in MainActor.assumeIsolated { self?.render(s) } }
        hud.show()

        installSafetyNet()

        switch Permissions.cameraStatus {
        case .notDetermined:
            CameraCapture.requestAccess { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.afterCameraDecision() } }
            }
        default:
            afterCameraDecision()
        }

        // İzin sonradan verilirse (Sistem Ayarları) kendiliğinden devreye girer.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { pipeline.shutdown() }

    // MARK: İzin akışı

    private func afterCameraDecision() {
        if Permissions.cameraGranted { startPipeline() } else { setNotice(cameraDeniedText) }
        if !Permissions.accessibilityGranted { Permissions.promptAccessibility() }
    }

    private var cameraDeniedText: String { "Kamera izni yok. Menüden Sistem Ayarları'nı açıp izin verin." }

    private func poll() {
        pipeline.setAccessibility(Permissions.accessibilityGranted)
        guard !paused, !starting, !up, Permissions.cameraGranted else { return }
        startPipeline()
    }

    // MARK: Boru hattı

    private func startPipeline() {
        guard !paused, !starting, !up else { return }
        starting = true
        epoch += 1
        let e = epoch
        pipeline.startAsync(deviceID: Settings.cameraID) { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.started(e, error) }
            }
        }
    }

    /// Çalışan/başlayan kamerayı kapatır; kuşak artar, kuyruktaki eski başlatma sonucu yok sayılır.
    private func stopPipeline(_ done: @escaping @Sendable () -> Void = {}) {
        epoch += 1
        up = false
        pipeline.stopAsync(completion: done)
    }

    private func started(_ e: Int, _ error: Error?) {
        starting = false
        if e != epoch {
            // Başlatma sürerken durdur/değiştir istendi (durdurma kuyrukta bu başlatmanın arkasında).
            // Güncel istek yeniden başlatılır; duraklatılmışsa durdurma kamerayı kapatır.
            startPipeline()
            return
        }
        if let error {
            up = false
            setNotice("Kamera hatası: \(Self.describe(error))")
        } else {
            up = true
            setNotice(nil)
        }
    }

    private static func describe(_ e: Error) -> String {
        switch e as? CameraError {
        case .noDevice: return "kamera bulunamadı"
        case .noFormat: return "uygun görüntü biçimi yok"
        case .notRunning: return "kamera oturumu başlamadı"
        case .input: return "kamera açılamadı (başka uygulama kullanıyor olabilir)"
        case nil: return e.localizedDescription
        }
    }

    /// Kamera düştü (çıkarıldı/oturum hatası): bırak, uyar; 2 sn'lik yoklama yeniden başlatmayı dener.
    private func cameraFailed(_ why: String) {
        guard !paused, up else { return }
        Tani.yaz("kamera_hata \(why)")
        stopPipeline()
        setNotice("Kamera kesildi (\(why)). Yeniden bağlanılıyor…")
    }

    private func setNotice(_ text: String?) {
        notice = text
        if !paused { hud.update(hud: HUDState(), status: text) }
    }

    /// HUD güncellemesi (ana iş parçacığı). Tanılama kapalıysa durum satırı nil.
    private func render(_ s: PipelineSnapshot) {
        guard !paused, up else { return }
        if CGFloat(s.aspect) != lastAspect { lastAspect = CGFloat(s.aspect); hud.cameraAspect = lastAspect }
        var status = notice
        if status == nil, diagnostics {
            status = String(format: "%@ · %.0f fps · tespit %.1f ms · gecikme %.1f ms",
                            s.camera, s.fps, s.detectMs, s.latencyMs)
        }
        hud.update(hud: s.hud, status: status)
    }

    // MARK: Duraklat / sürdür

    func togglePause() { paused ? resume() : pause() }

    func pause() {
        guard !paused else { return }
        Tani.yaz("duraklat")
        paused = true
        menuBar.setPaused(true)
        // Sıra: motor reset, releaseAll, kamera durur (kuyrukta), sonra HUD gizlenir.
        stopPipeline { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.paused == true { self?.hud.hide() } } }
        }
    }

    func resume() {
        guard paused else { return }
        Tani.yaz("surdur")
        paused = false
        menuBar.setPaused(false)
        hud.show()
        startPipeline()
    }

    // MARK: Menü eylemleri

    func setPointerMode(_ m: PointerMode) { Settings.pointerMode = m; pipeline.setPointerMode(m) }
    func setPointerSpeed(_ v: Double) {
        Settings.pointerSpeed = v; pipeline.setPointerSpeed(v)
        Tani.yaz("imlec_hizi \(v)")
    }
    func setThrow(_ on: Bool) {
        Settings.throwEnabled = on; pipeline.setThrow(on)
        Tani.yaz("firlatma \(on ? 1 : 0)")
    }
    func setZoomStyle(_ z: ZoomStyle) { Settings.zoomStyle = z; pipeline.setZoomStyle(z) }
    func setGhostStyle(_ g: GhostStyle) { Settings.ghostStyle = g; hud.ghostStyle = g }
    func toggleDiagnostics() { diagnostics.toggle(); Settings.diagnostics = diagnostics }

    func selectCamera(_ id: String) {
        Settings.cameraID = id
        guard !paused else { return }
        stopPipeline()
        startPipeline()
    }

    func toggleRecording() {
        if recorder.isRecording { recorder.stop() }
        else if !recorder.start() { setNotice("Kayıt başlatılamadı (klasör yazılamıyor).") }
    }

    func openRecordings() {
        try? FileManager.default.createDirectory(at: Recorder.directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Recorder.directory)
    }

    // MARK: Güvenlik ağı

    private func installSafetyNet() {
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [pipeline] in
                pipeline.shutdown()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { Tani.yaz("uyku neden=\(name.rawValue)"); self?.pause() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { Tani.yaz("kilit ekran_kilitli"); self?.pause() } }
    }
}
