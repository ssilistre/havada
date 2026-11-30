import Foundation
@testable import HavadaCore

/// Motoru sanal saatle koşturan iz koşturucu ve değişmez denetleyici.
struct EngineRun {
    var events: [(t: Double, action: Action)] = []
    /// Her karede eylemler uygulandıktan sonraki imleç.
    var cursor: [(t: Double, p: Point)] = []
    var modes: [(t: Double, modes: [HandMode])] = []
    var actions: [Action] { events.map(\.action) }
    var nonMove: [Action] { actions.filter { if case .moveTo = $0 { return false }; return true } }

    func cursorAt(_ time: Double) -> Point {
        (cursor.last { $0.t <= time + 1e-9 } ?? cursor.first ?? (0, EngineHarness.start)).p
    }
    func events(from: Double, to: Double) -> [Action] { events.filter { $0.t >= from - 1e-9 && $0.t < to - 1e-9 }.map(\.action) }
}

enum EngineHarness {
    static let screen = Rect(x: 0, y: 0, width: 2560, height: 1440)
    static let start = Point(x: 1280, y: 720)

    /// `finish`: iz sonunda `reset()` çağrılır ve eylemleri son kareye eklenir (değişmez denetimi kapanışı görsün).
    static func run(_ frames: [HandFrame], config: Config = Config(), finish: Bool = true,
                    stopAfter: Double = .infinity, engine: GestureEngine? = nil) -> EngineRun {
        let e = engine ?? GestureEngine(config: config)
        var r = EngineRun()
        var cur = start
        var lastT = 0.0
        for f in frames where f.time <= stopAfter {
            let o = e.process(f, context: PointerContext(cursor: cur, screen: screen))
            for a in o.actions {
                r.events.append((f.time, a))
                switch a { case .moveTo(let p), .warpTo(let p): cur = p; default: break }
            }
            r.cursor.append((f.time, cur))
            r.modes.append((f.time, o.hud.hands.map(\.mode)))
            lastT = f.time
        }
        if finish { for a in e.reset() { r.events.append((lastT, a)) } }
        return r
    }

    /// Eylem akışının değişmezleri; ihlal listesi (boşsa temiz).
    static func violations(_ events: [Action], start: Point = start, maxJump: Double = 400) -> [String] {
        var v = [String]()
        var down = Set<String>()
        var scrolling = false, zooming = false, grabbing = false
        var cur = start
        for (i, a) in events.enumerated() {
            switch a {
            case .moveTo(let p):
                let j = hypot(p.x - cur.x, p.y - cur.y)
                if j > maxJump { v.append("#\(i) moveTo sıçraması \(j)") }
                cur = p
            case .warpTo(let p): cur = p
            case .mouseDown(let b, _):
                if !down.isEmpty { v.append("#\(i) ikinci mouseDown") }
                down.insert("\(b)")
            case .mouseUp(let b, _):
                if !down.contains("\(b)") { v.append("#\(i) eşsiz mouseUp") }
                down.remove("\(b)")
            case .scrollBegan: if scrolling { v.append("#\(i) çift scrollBegan") }; scrolling = true
            case .scrollChanged: if !scrolling { v.append("#\(i) scrollChanged faz dışı") }
            case .scrollEnded: if !scrolling { v.append("#\(i) eşsiz scrollEnded") }; scrolling = false
            case .zoomBegan: if zooming { v.append("#\(i) çift zoomBegan") }; zooming = true
            case .zoomChanged: if !zooming { v.append("#\(i) zoomChanged faz dışı") }
            case .zoomEnded: if !zooming { v.append("#\(i) eşsiz zoomEnded") }; zooming = false
            case .windowGrab: if grabbing { v.append("#\(i) çift windowGrab") }; grabbing = true
            case .windowMove: if !grabbing { v.append("#\(i) windowMove faz dışı") }
            case .windowRelease: if !grabbing { v.append("#\(i) eşsiz windowRelease") }; grabbing = false
            }
        }
        if !down.isEmpty { v.append("sonda basılı tuş: \(down)") }
        if scrolling { v.append("sonda açık kaydırma") }
        if zooming { v.append("sonda açık zoom") }
        if grabbing { v.append("sonda tutulan pencere") }
        return v
    }
}
