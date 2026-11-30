// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// El karelerini eyleme çeviren durum makinesi. Tek iş parçacığından çağrılır.
/// Zaman yalnız `frame.time`'dan okunur. El kimliği avuç konumundan (en yakın eşleme, en çok 2 el).
public final class GestureEngine {
    public var config: Config

    private enum State { case idle, pointing, pressing, dragging, scrolling, grabbing, zooming }

    private var state = State.idle
    /// Önceki karedeki durum (`pointing`'e dönüşü yakalamak için) ve dokunmanın kapalı olduğu son an.
    private var prevState = State.idle
    private var tapBlockUntil = -Double.infinity
    private var tracks: [HandTrack] = []
    private var nextId = 0
    private var primaryId: Int?

    /// Kendi ürettiğimiz imleç hedefleri (zaman damgalı); tıklama çapası buradan okunur.
    private var history: [(t: Double, p: Point)] = []

    // pressing
    private var pressKind = PinchKind.index
    private var pressStart = 0.0
    private var pressOrigin = Point.zero
    private var pressVirtual = Point.zero
    private var pressAnchor = Point.zero
    private var pressHandMove = Point.zero
    private var lastClick: (time: Double, point: Point, count: Int)?

    // grabbing
    private var grabLast = Point.zero
    private var speeds: [(t: Double, v: Point)] = []
    /// Yumruğun açılmaya başladığı an (onay beklenirken); kapanınca nil.
    private var releaseSince: Double?
    private var blockPinchUntil = -Double.infinity

    // zooming
    private var zoomPartner = -1
    private var zoomDist = 0.0
    private var zoomTime = 0.0
    private var lastAspect = 16.0 / 9.0

    public init(config: Config = Config()) { self.config = config }

    // MARK: - Giriş noktaları

    /// Bir kareyi işler. Zaman `frame.time`'dan okunur.
    public func process(_ frame: HandFrame, context: PointerContext) -> EngineOutput {
        let now = frame.time
        lastAspect = frame.aspect
        var out = [Action]()
        let feats = frame.hands.map { HandFeatures($0, aspect: frame.aspect, config: config) }

        for i in tracks.indices { tracks[i].gap = now - tracks[i].lastSeen; tracks[i].seen = false; tracks[i].mapper.config = config }

        // Uzun kopma: devreden çık.
        if let pid = primaryId, let p = track(pid), p.gap > config.disengageAfter {
            closeAll(&out)
            tracks.removeAll { $0.id == pid }
            primaryId = nil; state = .idle; prevState = .idle; history = []
        }

        let handTrack = match(frame.hands, feats, aspect: frame.aspect, now: now)

        // Kopma korunma süresini aştı: her şeyi kapat, avuç tutmadan pointing'e devam.
        if let pid = primaryId, let p = track(pid), p.gap > config.dropoutGrace { closeAll(&out) }
        if state == .zooming, let z = track(zoomPartner), z.gap > config.dropoutGrace { closeAll(&out) }
        if state == .zooming, track(zoomPartner) == nil { closeAll(&out) }

        updateTracks(now: now)

        if primaryId == nil { tryEngage(now: now, context: context) } else { warmCandidates(now: now, context: context) }
        if let pid = primaryId, let pi = trackIndex(pid), tracks[pi].seen {
            step(pi, now: now, aspect: frame.aspect, context: context, out: &out)
        }

        // HUD, `handTrack` indeksleri geçerliyken (budamadan önce) kurulur.
        let hudState = hud(frame, feats, handTrack)

        // Görülmeyen ikincil izleri buda; birincil `disengageAfter`'a kadar beklenir.
        tracks.removeAll { $0.id != primaryId && !$0.seen && now - $0.lastSeen > config.dropoutGrace }

        return EngineOutput(actions: out, hud: hudState)
    }

    /// Basılı tuşları ve açık jest fazlarını kapatan eylemleri döndürür, durumu sıfırlar.
    /// Duraklatma, kamera durması ve uygulama kapanışında çağrılır.
    public func reset() -> [Action] {
        var out = [Action]()
        closeAll(&out)
        state = .idle; prevState = .idle; primaryId = nil; tracks = []; history = []
        return out
    }

    // MARK: - İz yönetimi

    private func track(_ id: Int) -> HandTrack? { tracks.first { $0.id == id } }
    private func trackIndex(_ id: Int) -> Int? { tracks.firstIndex { $0.id == id } }

    /// Geçerli elleri izlere eşler (açgözlü; maliyet = avuç ile izin sabit hızla öngörülen ya da son bilinen konumu arası en küçük mesafe).
    /// `matchMaxDistance` üstündeki el mevcut ize bağlanmaz (kimlik takası/devralma olmaz). Dönüş: el indeksi → iz indeksi.
    private func match(_ hands: [HandObservation], _ feats: [HandFeatures], aspect: Double, now: Double) -> [Int?] {
        var result = [Int?](repeating: nil, count: feats.count)
        func palm(_ f: HandFeatures) -> Point { Point(x: f.palmCenter.x * aspect, y: f.palmCenter.y) }
        func predicted(_ tr: HandTrack) -> Point {
            let dt = min(max(now - tr.lastSeen, 0), config.dropoutGrace)
            return Point(x: tr.palm.x + tr.palmVelocity.x * dt, y: tr.palm.y + tr.palmVelocity.y * dt)
        }
        var pairs: [(d: Double, h: Int, t: Int)] = []
        for (h, f) in feats.enumerated() where f.isTrackable {
            for (t, tr) in tracks.enumerated() {
                // Öngörü gürültülü karelerde şişebilir (hız tahmini sıçrar): son bilinen konum da aday sayılır.
                let pp = predicted(tr)
                let d = min(hypot(palm(f).x - pp.x, palm(f).y - pp.y), hypot(palm(f).x - tr.palm.x, palm(f).y - tr.palm.y))
                if d <= config.matchMaxDistance { pairs.append((d, h, t)) }
            }
        }
        pairs.sort { $0.d < $1.d }
        var usedH = Set<Int>(), usedT = Set<Int>()
        for pr in pairs where !usedH.contains(pr.h) && !usedT.contains(pr.t) {
            result[pr.h] = pr.t; usedH.insert(pr.h); usedT.insert(pr.t)
        }
        for (h, f) in feats.enumerated() where f.isTrackable && result[h] == nil && tracks.count < 2 {
            tracks.append(HandTrack(id: nextId, config: config, now: now))
            nextId += 1
            result[h] = tracks.count - 1
        }
        for h in feats.indices {
            guard let t = result[h] else { continue }
            // Güvensiz parmak ucu/bilek özellikleri izin son bilinen değerinden tutulur; eşleme ham özelliklerle yapıldı.
            let f = HandFeatures(hands[h], aspect: aspect, config: config, previous: tracks[t].features, time: now)
            guard f.isValid else { continue }
            let p = palm(f), dt = now - tracks[t].lastSeen
            if dt > config.dropoutGrace { tracks[t].palmVelocity = .zero }
            else if dt > 1e-3 {   // sayısal koruma: ~aynı damgalı iki kare hızı şişirip öngörüyü sınır dışına atmasın
                tracks[t].palmVelocity = Point(x: (p.x - tracks[t].palm.x) / dt, y: (p.y - tracks[t].palm.y) / dt)
            }   // dt ≤ 1e-3 (yinelenen/geri giden/neredeyse aynı damga): hız korunur
            tracks[t].seen = true; tracks[t].features = f; tracks[t].palm = p; tracks[t].lastSeen = now
        }
        return result
    }

    /// İşaret uzanmışken (işaret pozu, dokunma, pinch) yumruk ihtimali yoktur: sürükleme/dokunma kararı ertelenmez.
    private func isFistLike(_ f: HandFeatures) -> Bool {
        guard f.curlIndex <= config.extendThreshold else { return false }
        return f.isFist || (f.curlRing < config.curlThreshold && f.curlLittle < config.curlThreshold)
    }

    private func fistConfirmed(_ tr: HandTrack, now: Double) -> Bool {
        tr.fistSince.map { now - $0 >= config.fistConfirm } ?? false
    }

    /// Yumruk ihtimali var ama henüz kesin değil: yüzük + serçe kıvrık, yumruk onaylanmadı ve `fistConfirm` dolmadı
    /// (ya da tam yumruk oluşuyor, onayı bekleniyor). Sürükleme/kaydırma kararı bu sürede ertelenir.
    private func fistPending(_ tr: HandTrack, _ f: HandFeatures, now: Double) -> Bool {
        guard isFistLike(f), !fistConfirmed(tr, now: now) else { return false }
        return tr.fistSince != nil || now - (tr.fistLikeSince ?? now) < config.fistConfirm
    }

    private func updateTracks(now: Double) {
        for i in tracks.indices {
            guard tracks[i].seen, let f = tracks[i].features else {
                tracks[i].engageSince = nil; tracks[i].fistSince = nil; tracks[i].fistLikeSince = nil
                continue
            }
            // Devreye girme pozu ikincil elde de izlenir: birincil devreden çıkınca bekleme yeniden başlamaz.
            if tracks[i].id != primaryId {
                if f.isEngagePose {
                    if tracks[i].engageSince == nil { tracks[i].engageSince = now; tracks[i].mapper.reset() }
                } else { tracks[i].engageSince = nil }
            }
            // Yumruk: dört parmak kıvrık VE işaret pinch'i kapalı değil VE pinch durumu açık (pinch'ten yumruğa geçiş yok).
            let fistNow = f.isFist && f.pinchIndex > config.pinchExit && !tracks[i].closed
            if fistNow { if tracks[i].fistSince == nil { tracks[i].fistSince = now } } else { tracks[i].fistSince = nil }
            if isFistLike(f) { if tracks[i].fistLikeSince == nil { tracks[i].fistLikeSince = now } } else { tracks[i].fistLikeSince = nil }
            let allow: Bool
            if tracks[i].id == primaryId {
                allow = state == .pointing && now >= blockPinchUntil && !fistConfirmed(tracks[i], now: now)
            } else {
                allow = true
            }
            tracks[i].updatePinch(now: now, config: config, allow: allow)
        }
    }

    private func tryEngage(now: Double, context: PointerContext) {
        var best: Int?
        for (i, t) in tracks.enumerated() {
            guard let s = t.engageSince, now - s >= config.engageHold else { continue }
            if best == nil || s < tracks[best!].engageSince! { best = i }
        }
        if let b = best {
            primaryId = tracks[b].id; state = .pointing; history = []; lastClick = nil
            // Jest, pinch bir kez açılıp yeniden kapanınca başlar: kapalı gelen el kendiliğinden pressing'e girmez.
            tracks[b].latchPinch()
            for i in tracks.indices { tracks[i].engageSince = nil }
        } else {
            warmCandidates(now: now, context: context)
        }
    }

    /// Devreye girmeden önce haritalayıcı ısınır (imleç hareketi uygulanmaz).
    private func warmCandidates(now: Double, context: PointerContext) {
        for i in tracks.indices where tracks[i].engageSince != nil && tracks[i].id != primaryId && tracks[i].seen {
            guard let f = tracks[i].features else { continue }
            _ = tracks[i].mapper.update(palm: f.palmCenter, handScale: f.handScale, aspect: lastAspect, time: now, context: context)
        }
    }


    // MARK: - Birincil el durum makinesi

    private func step(_ pi: Int, now: Double, aspect: Double, context: PointerContext, out: inout [Action]) {
        guard let f = tracks[pi].features else { return }
        let c = config
        let ctxCursor = state == .pressing ? pressVirtual : context.cursor
        let target = tracks[pi].mapper.update(
            palm: f.palmCenter, handScale: f.handScale, aspect: aspect, time: now,
            context: PointerContext(cursor: ctxCursor, screen: context.screen))
        let delta = tracks[pi].mapper.delta, vel = tracks[pi].mapper.velocity
        let fistOK = fistConfirmed(tracks[pi], now: now)
        let partner = tracks.indices.first { tracks[$0].id != primaryId && tracks[$0].seen }
        if state == .pointing && prevState != .pointing { tapBlockUntil = now + c.tapBlockAfterGesture; tracks[pi].tap.reset() }
        prevState = state
        if state != .pointing { tracks[pi].tap.reset() }

        switch state {
        case .idle:
            break

        case .pointing:
            if fistOK {
                startGrab(pi, target: target, now: now, vel: vel, rewind: true, out: &out)
            } else if tracks[pi].closed, let k = tracks[pi].kind {
                tracks[pi].tap.reset()
                pressKind = k; pressStart = now
                pressOrigin = target; pressVirtual = target; pressHandMove = .zero
                pressAnchor = anchor(for: tracks[pi].closeStart(k, config: c), fallback: target)
                state = .pressing
                if k == .index { tryZoom(pi, partner, now: now, out: &out) }
            } else {
                // Dokunma: pinch açık, işaret DÜZ (dokunuşta parmak düz kalıp MCP'den döner; pinch'e hazırlanırken PIP bükülür, düzlük düşer) ve işaret ucu + MCP'ler güvenilirken izlenir. Dip sürerken imleç donar (parmak oynarken kayma yok).
                var tap = TapDetector.Result.none
                if f.tapMeasured && f.curlIndex > c.extendThreshold && f.pinchIndex > c.pinchExit && now >= tapBlockUntil {
                    tap = tracks[pi].tap.feed(time: now, point: f.tapPoint, speed: hypot(vel.x, vel.y), config: c)
                } else { tracks[pi].tap.reset() }
                switch tap {
                case .dip: break
                case .tap(let start): fireTap(start: start, target: target, now: now, out: &out)
                case .none, .aborted: out.append(.moveTo(target)); push(now, target)
                }
            }

        case .pressing:
            pressVirtual = target
            pressHandMove = Point(x: pressHandMove.x + delta.x, y: pressHandMove.y + delta.y)
            // Basılı pinch'ten yumruğa geçiş yok: önce pinch açılır, yumruk pointing'de onaylanır.
            if !tracks[pi].closed {
                // Yumruk oluşuyorsa (pinch açılması yumruğa geçiş olabilir) onay ya da vazgeçme beklenir; tıklama çıkmaz.
                if !fistPending(tracks[pi], f, now: now) {
                    if tracks[pi].releaseMeasured { releasePress(pi, now: now, out: &out) }
                    else { tracks[pi].latchPinch(); state = .pointing; history = [(now, pressAnchor)] }   // güvensiz uçla "açılma": tık yok, iptal
                }
            } else if pressKind == .index, tryZoom(pi, partner, now: now, out: &out) {
                // zoom başladı, tıklama iptal
            } else if pressKind == .index {
                let disp = Point(x: target.x - pressOrigin.x, y: target.y - pressOrigin.y)
                let moved = hypot(disp.x, disp.y) > c.dragDeadzone
                if (moved || now - pressStart >= c.pressHold) && !tracks[pi].isReleasing && !fistPending(tracks[pi], f, now: now) {
                    out.append(.warpTo(pressAnchor)); out.append(.mouseDown(.left, clickCount: 1))
                    lastClick = nil
                    state = .dragging
                    history = [(now, pressAnchor)]
                    if moved { out.append(.moveTo(Point(x: pressAnchor.x + disp.x, y: pressAnchor.y + disp.y))) }
                }
            } else if hypot(pressHandMove.x, pressHandMove.y) > c.scrollDeadzone, !tracks[pi].isReleasing, !fistPending(tracks[pi], f, now: now) {
                out.append(.scrollBegan)
                out.append(.scrollChanged(dx: delta.x * c.scrollGain, dy: delta.y * c.scrollGain))
                state = .scrolling
            }

        case .dragging:
            if !tracks[pi].closed {
                out.append(.mouseUp(.left, clickCount: 1)); state = .pointing; history = [(now, target)]
            } else { out.append(.moveTo(target)) }

        case .scrolling:
            if !tracks[pi].closed {
                out.append(.scrollEnded(vx: vel.x * c.scrollGain, vy: vel.y * c.scrollGain)); state = .pointing
            } else {
                out.append(.scrollChanged(dx: delta.x * c.scrollGain, dy: delta.y * c.scrollGain))
            }

        case .grabbing:
            speeds.append((now, vel)); speeds.removeAll { $0.t < now - c.throwWindow - 2 * c.releaseConfirm }
            let curlMax = max(f.curlIndex, f.curlMiddle, f.curlRing, f.curlLittle)
            if curlMax > c.curlNeutral + c.grabReleaseMargin {
                if releaseSince == nil { releaseSince = now }
            } else { releaseSince = nil }
            if let rs = releaseSince, now - rs >= c.releaseConfirm {
                // Açılma onaylandı. Fırlatma hızı açılma başlamadan önceki `throwWindow` penceresinden ölçülür.
                var cmd: WindowCommand?
                if c.throwEnabled, let peak = speeds.filter({ $0.t >= rs - c.throwWindow }).max(by: { hypot($0.v.x, $0.v.y) < hypot($1.v.x, $1.v.y) }),
                   hypot(peak.v.x, peak.v.y) > c.throwSpeed {
                    if abs(peak.v.y) > abs(peak.v.x) { cmd = peak.v.y < 0 ? c.throwUp : c.throwDown } else { cmd = c.throwSide }
                }
                out.append(.windowRelease(cmd))
                state = .pointing; speeds = []; releaseSince = nil
                blockPinchUntil = now + c.pinchBlockAfterRelease
                tracks[pi].latchPinch()
                history = [(now, target)]
            } else {
                out.append(.moveTo(target))
                out.append(.windowMove(dx: target.x - grabLast.x, dy: target.y - grabLast.y))
                grabLast = target
            }

        case .zooming:
            guard let z = trackIndex(zoomPartner), tracks[z].seen else { break }
            if !tracks[pi].closed || !tracks[z].closed {
                out.append(.zoomEnded)
                for i in [pi, z] where tracks[i].closed { tracks[i].latchPinch() }
                state = .pointing; history = []
            } else {
                let d = hypot(tracks[pi].palm.x - tracks[z].palm.x, tracks[pi].palm.y - tracks[z].palm.y)
                let a = 1 - exp(-(now - zoomTime) / max(c.zoomSmoothing, 1e-6))
                let s = zoomDist + a * (d - zoomDist)
                if s > 1e-6, zoomDist > 1e-6 {
                    out.append(.zoomChanged(magnification: c.zoomGain * log(s / zoomDist)))
                }
                zoomDist = s; zoomTime = now
            }
        }
    }

    /// `rewind`: yumruk kapanmaya başlamadan önceki imleç konumunda tut (kapanırken kayan konum kullanılmaz);
    /// ilk `windowMove` farkı kapatır. Basılı pinch'ten gelişte geçmiş yok, hedef kullanılır.
    private func startGrab(_ pi: Int, target: Point, now: Double, vel: Point, rewind: Bool, out: inout [Action]) {
        // Geri sarma anı yumruğun kapanmaya başladığı andan eskiye gitmez (yüzük/serçe uzun süredir kıvrıksa
        // `fistLikeSince` bayattır, `history` yalnız son 2 sn'yi tutar).
        let closeStart = max(tracks[pi].fistLikeSince ?? now, (tracks[pi].fistSince ?? now) - config.fistConfirm)
        let at = rewind ? anchor(for: closeStart, fallback: target) : target
        out.append(.windowGrab(at: at))
        grabLast = at; speeds = [(now, vel)]; state = .grabbing; releaseSince = nil
    }

    /// Basılı pinch (karar öncesi) bırakıldı.
    private func releasePress(_ pi: Int, now: Double, out: inout [Action]) {
        defer { state = .pointing; history = [(now, pressAnchor)] }
        if pressKind == .index {
            // Kısa işaret pinch'i yalnız `pinchTapClicks` açıksa tıklar; yoksa karar öncesi bırakma olaysızdır.
            if config.pinchTapClicks { leftClick(at: pressAnchor, start: pressStart, out: &out) }
        } else {
            out.append(.warpTo(pressAnchor)); out.append(.mouseDown(.right, clickCount: 1)); out.append(.mouseUp(.right, clickCount: 1))
            lastClick = nil
        }
    }

    /// Sol tık (çift tık: `doubleClickInterval` ve `doubleClickRadius` içinde ikinci tık `clickCount` 2).
    private func leftClick(at p: Point, start: Double, out: inout [Action]) {
        let n = (lastClick.map {
            $0.count == 1 && start - $0.time <= config.doubleClickInterval
                && hypot(p.x - $0.point.x, p.y - $0.point.y) <= config.doubleClickRadius
        } ?? false) ? 2 : 1
        out.append(.warpTo(p)); out.append(.mouseDown(.left, clickCount: n)); out.append(.mouseUp(.left, clickCount: n))
        lastClick = (start, p, n)
    }

    /// Dokunma dönüşü: tık, dip başlamadan önceki imleç konumunda (pinch tıkındaki geri sarma ile aynı çapa).
    private func fireTap(start: Double, target: Point, now: Double, out: inout [Action]) {
        let at = anchor(for: start, fallback: target)
        leftClick(at: at, start: start, out: &out)
        history = [(now, at)]
    }

    /// Basılı işaret pinch'i + ikinci elin onaylı işaret pinch'i → zoom (tıklama iptal, fare olayı yok).
    @discardableResult
    private func tryZoom(_ pi: Int, _ partner: Int?, now: Double, out: inout [Action]) -> Bool {
        guard let z = partner, tracks[z].closed, tracks[z].kind == .index else { return false }
        zoomPartner = tracks[z].id
        zoomDist = hypot(tracks[pi].palm.x - tracks[z].palm.x, tracks[pi].palm.y - tracks[z].palm.y)
        zoomTime = now
        out.append(.zoomBegan)
        state = .zooming
        return true
    }

    /// Her şeyi kapatır (idempotent): durum `pointing`e (ya da `idle`) döner.
    private func closeAll(_ out: inout [Action]) {
        switch state {
        case .dragging: out.append(.mouseUp(.left, clickCount: 1))
        case .scrolling: out.append(.scrollEnded(vx: 0, vy: 0))
        case .zooming: out.append(.zoomEnded)
        case .grabbing: out.append(.windowRelease(nil))
        case .idle, .pointing, .pressing: break
        }
        if state != .idle { state = .pointing }
        speeds = []; history = []; lastClick = nil; releaseSince = nil
        for i in tracks.indices { tracks[i].latchPinch(); tracks[i].tap.reset() }
    }

    // MARK: - Çapa ve geçmiş

    private func push(_ t: Double, _ p: Point) {
        history.append((t, p))
        let cut = t - 2.0
        if let k = history.firstIndex(where: { $0.t >= cut }), k > 0 { history.removeFirst(k) }
    }

    /// `closeStart - clickRewind` anındaki (ya da ondan önceki son) imleç hedefi.
    private func anchor(for closeStart: Double, fallback: Point) -> Point {
        let tq = closeStart - config.clickRewind
        return history.last(where: { $0.t <= tq })?.p ?? history.first?.p ?? fallback
    }

    // MARK: - HUD

    private func hud(_ frame: HandFrame, _ feats: [HandFeatures], _ handTrack: [Int?]) -> HUDState {
        var hands = [HandHUD]()
        var edge = false
        for (h, obs) in frame.hands.enumerated() {
            guard let t = handTrack[h], let f = tracks.indices.contains(t) ? tracks[t].features : nil else {
                hands.append(HandHUD(points: obs.points, mode: .idle, pinch: 0, engageProgress: 0, isPrimary: false))
                continue
            }
            let tr = tracks[t]
            let isPrimary = tr.id == primaryId
            var mode = HandMode.idle
            var progress = 0.0
            if primaryId == nil {
                if let s = tr.engageSince {
                    mode = .engaging
                    progress = min(max((frame.time - s) / max(config.engageHold, 1e-6), 0), 1)
                }
            } else if isPrimary {
                switch state {
                case .idle: mode = .idle
                case .pointing: mode = .pointing
                case .pressing: mode = .pressing
                case .dragging: mode = .dragging
                case .scrolling: mode = .scrolling
                case .grabbing: mode = .grabbing
                case .zooming: mode = .zooming
                }
                edge = f.nearEdge
            } else if state == .zooming {
                mode = .zooming
            }
            let d = tr.kind.map { tr.pinchDistance($0) } ?? min(f.pinchIndex, f.pinchMiddle)
            let ratio = min(max((config.pinchExit - d) / (config.pinchExit - config.pinchEnter), 0), 1)
            hands.append(HandHUD(points: obs.points, mode: mode, pinch: ratio, engageProgress: progress, isPrimary: isPrimary))
        }
        return HUDState(hands: hands, edgeWarning: edge)
    }
}
