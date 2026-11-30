// Created by Semih Silistre / https://ssilistre.dev
// Çekirdeğin Action'larını macOS girdisine çevirir. Karar vermez (eşik/jest mantığı yok).
// İş parçacığı modeli: tüm değişken durum tek seri kuyrukta (`queue`); 120 Hz zamanlayıcı da aynı kuyrukta
// koşar, bu yüzden perform/tik/pointerContext arasında veri yarışı olamaz. Yakalama kuyruğu `perform`ta
// beklemez (async); `pointerContext` kısa süre bekler (sync) ve önceki perform'ların etkisini görür.
import ApplicationServices
import CoreGraphics
import Foundation
import HavadaCore

enum ZoomStyle { case magnify, commandScroll }

final class InputInjector {
    private let config: Config
    private let queue = DispatchQueue(label: "havada.input", qos: .userInteractive)
    private let windowQueue = DispatchQueue(label: "havada.window", qos: .userInteractive)
    private let gestures = GestureEvents()
    private let windows = WindowController()
    private let moveEvent: CGEvent?

    // --- yalnız `queue` üzerinde ---
    private var timer: DispatchSourceTimer?
    private var glide: CursorGlide
    private var momentum: ScrollMomentum?
    private var momentumStarted = false
    private var leftDown = false, rightDown = false
    private var clickState: Int64 = 1
    private var scrollOpen = false, zoomOpen = false
    private var lastTick: UInt64 = 0
    private var lastPost: UInt64 = 0
    private var lastPosted: Point
    private var remX = 0.0, remY = 0.0
    private var screens: [Rect] = []
    private var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
    private var _zoomStyle = ZoomStyle.magnify

    var zoomStyle: ZoomStyle {
        get { queue.sync { _zoomStyle } }
        set { queue.async { self._zoomStyle = newValue } }
    }

    static var hasPostPermission: Bool { CGPreflightPostEventAccess() }

    init(config: Config) {
        self.config = config
        let real = Self.realCursor() ?? .zero
        glide = CursorGlide(position: real, tau: config.glideTau)
        lastPosted = real
        moveEvent = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                            mouseCursorPosition: CGPoint(x: real.x, y: real.y), mouseButton: .left)
        refreshScreens()
    }

    // MARK: Yaşam döngüsü

    func start() {
        queue.sync {
            guard timer == nil else { return }
            lastTick = DispatchTime.now().uptimeNanoseconds
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 120), leeway: .microseconds(100))
            t.setEventHandler { [unowned self] in tick() }
            timer = t
            t.resume()
        }
    }

    func stop() {
        queue.sync {
            releaseAllLocked()
            timer?.cancel()
            timer = nil
        }
    }

    /// Basılı tuşlar, açık kaydırma/zoom fazı, atalet ve tutulan pencere kapatılır. Çift çağrı güvenli.
    func releaseAll() { queue.sync { releaseAllLocked() } }

    private func releaseAllLocked() {
        let p = cg(glide.position)
        if leftDown { leftDown = false; postButton(.leftMouseUp, .left, p) }
        if rightDown { rightDown = false; postButton(.rightMouseUp, .right, p) }
        if scrollOpen { scrollOpen = false; gestures.scroll(dx: 0, dy: 0, phase: .ended, momentum: .none, at: p) }
        stopMomentum(p)
        if zoomOpen { zoomOpen = false; if _zoomStyle == .magnify { gestures.magnify(0, phase: .ended, at: p) } }
        gestures.resetAccumulators()
        windowQueue.async { [windows] in windows.release(nil) }
    }

    // MARK: Çekirdekten gelen eylemler

    func perform(_ actions: [Action]) {
        queue.async { [self] in
            for a in actions { apply(a) }
        }
    }

    func pointerContext() -> PointerContext {
        queue.sync {
            // Kullanıcı gerçek fareyi oynattıysa glide oraya oturur; yoksa el imleci eski yerine çeker.
            if let real = Self.realCursor(),
               hypot(real.x - glide.position.x, real.y - glide.position.y) > 3,
               DispatchTime.now().uptimeNanoseconds &- lastPost > 150_000_000 {
                glide.snap(to: real)
                lastPosted = real
            }
            refreshScreens()
            let cursor = glide.target
            let screen = ScreenMath.rect(containingOrNearest: cursor, in: screens)
                ?? Rect(x: 0, y: 0, width: 1, height: 1)
            return PointerContext(cursor: cursor, screen: screen)
        }
    }

    private func apply(_ action: Action) {
        let p = cg(glide.position)
        switch action {
        case .moveTo(let t):
            glide.setTarget(ScreenMath.clamp(t, to: screens))
        case .warpTo(let t):
            let c = ScreenMath.clamp(t, to: screens)
            glide.snap(to: c)
            postPointer(c)
        case .mouseDown(let b, let count):
            clickState = Int64(count)
            switch b {
            case .left: leftDown = true; postButton(.leftMouseDown, .left, p)
            case .right: rightDown = true; postButton(.rightMouseDown, .right, p)
            }
        case .mouseUp(let b, let count):
            clickState = Int64(count)
            switch b {
            case .left where leftDown: leftDown = false; postButton(.leftMouseUp, .left, p)
            case .right where rightDown: rightDown = false; postButton(.rightMouseUp, .right, p)
            default: break // basılı olmayan tuş için yetim mouseUp gönderilmez
            }
        case .scrollBegan:
            stopMomentum(p)
            gestures.resetAccumulators()
            scrollOpen = true
            gestures.scroll(dx: 0, dy: 0, phase: .began, momentum: .none, at: p)
        case .scrollChanged(let dx, let dy):
            if !scrollOpen {
                stopMomentum(p)
                scrollOpen = true
                gestures.scroll(dx: 0, dy: 0, phase: .began, momentum: .none, at: p)
            }
            gestures.scroll(dx: dx, dy: dy, phase: .changed, momentum: .none, at: p)
        case .scrollEnded(let vx, let vy):
            if scrollOpen {
                scrollOpen = false
                gestures.scroll(dx: 0, dy: 0, phase: .ended, momentum: .none, at: p)
            }
            momentum = ScrollMomentum(vx: vx, vy: vy, friction: config.momentumFriction, stopSpeed: config.momentumStopSpeed)
            momentumStarted = false
        case .zoomBegan:
            zoomOpen = true
            gestures.resetAccumulators()
            if _zoomStyle == .magnify { gestures.magnify(0, phase: .began, at: p) }
        case .zoomChanged(let m):
            if !zoomOpen {
                zoomOpen = true
                if _zoomStyle == .magnify { gestures.magnify(0, phase: .began, at: p) }
            }
            if _zoomStyle == .magnify { gestures.magnify(m, phase: .changed, at: p) }
            else { gestures.commandScrollZoom(m, at: p) }
        case .zoomEnded:
            if zoomOpen {
                zoomOpen = false
                if _zoomStyle == .magnify { gestures.magnify(0, phase: .ended, at: p) }
            }
        case .windowGrab(let at):
            // AX çağrıları yavaş olabilir: tik'i bloke etmesin diye ayrı seri kuyrukta (sıra korunur).
            windowQueue.async { [windows] in _ = windows.grab(at: at) }
        case .windowMove(let dx, let dy):
            windowQueue.async { [windows] in windows.move(dx: dx, dy: dy) }
        case .windowRelease(let c):
            windowQueue.async { [windows] in windows.release(c) }
        }
    }

    // MARK: 120 Hz tik

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = min(Double(now &- lastTick) / 1e9, 0.1)
        lastTick = now
        if let p = glide.step(dt: dt) { postPointer(p) }
        if momentum != nil {
            let p = cg(glide.position)
            if let d = momentum!.step(dt: dt) {
                gestures.scroll(dx: d.dx, dy: d.dy, phase: .none,
                                momentum: momentumStarted ? .continue : .begin, at: p)
                momentumStarted = true
            } else {
                stopMomentum(p)
            }
        }
    }

    // MARK: Olay gönderimi

    private func stopMomentum(_ p: CGPoint) {
        guard momentum != nil else { return }
        momentum = nil
        if momentumStarted { gestures.scroll(dx: 0, dy: 0, phase: .none, momentum: .end, at: p) }
        momentumStarted = false
    }

    /// Hareket/sürükleme olayı. Tek olay nesnesi yeniden kullanılır (post kopyalar): tik başına ayırma yok.
    private func postPointer(_ pos: Point) {
        guard let e = moveEvent else { return }
        let fx = pos.x - lastPosted.x + remX, fy = pos.y - lastPosted.y + remY
        let ix = fx.rounded(.towardZero), iy = fy.rounded(.towardZero)
        remX = fx - ix; remY = fy - iy
        lastPosted = pos
        let (type, button): (CGEventType, Int64) =
            leftDown ? (.leftMouseDragged, 0) : rightDown ? (.rightMouseDragged, 1) : (.mouseMoved, 0)
        e.type = type
        e.location = cg(pos)
        e.setIntegerValueField(.mouseEventButtonNumber, value: button)
        e.setIntegerValueField(.mouseEventClickState, value: clickState)
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(ix))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(iy))
        e.post(tap: .cghidEventTap)
        lastPost = DispatchTime.now().uptimeNanoseconds
    }

    /// Tıklama seyrek olduğu için olay başına nesne kabul.
    private func postButton(_ type: CGEventType, _ button: CGMouseButton, _ p: CGPoint) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: clickState)
        e.post(tap: .cghidEventTap)
        lastPost = DispatchTime.now().uptimeNanoseconds
    }

    // MARK: Yardımcılar

    private func cg(_ p: Point) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    private static func realCursor() -> Point? {
        guard let l = CGEvent(source: nil)?.location else { return nil }
        return Point(x: l.x, y: l.y)
    }

    /// Ekran listesi sabit kapasiteli tamponla yenilenir (ayırma yok); bağlantı değişimini yakalar.
    private func refreshScreens() {
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displayIDs.count), &displayIDs, &n) == .success else { return }
        screens.removeAll(keepingCapacity: true)
        for i in 0..<Int(n) {
            let b = CGDisplayBounds(displayIDs[i])
            screens.append(Rect(x: b.minX, y: b.minY, width: b.width, height: b.height))
        }
    }
}
