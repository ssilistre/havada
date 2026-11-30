// Created by Semih Silistre / https://ssilistre.dev
// HUD görünümü: sabit CALayer ağacı. Karar vermez, yalnız HUDState çizer; fare olayı yakalamaz.
import AppKit
import QuartzCore
import HavadaCore

enum GhostStyle { case fullscreen, corner, off }

private enum Palette {
    static let cyan = CGColor(red: 0.30, green: 0.92, blue: 1.0, alpha: 1)
    static let amber = CGColor(red: 1.0, green: 0.68, blue: 0.14, alpha: 1)
    static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    static let gray = CGColor(red: 0.62, green: 0.67, blue: 0.72, alpha: 1)
}

/// Geniş düşük alfa + ince parlak çizgi: ucuz parıltı (gölge/blur yok).
private final class StrokePair {
    let glow = CAShapeLayer()
    let line = CAShapeLayer()
    init(parent: CALayer, glowWidth: CGFloat, lineWidth: CGFloat) {
        for l in [glow, line] {
            l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round
            parent.addSublayer(l)
        }
        glow.lineWidth = glowWidth; line.lineWidth = lineWidth
    }
    var path: CGPath? { didSet { glow.path = path; line.path = path } }
    var isHidden = false { didSet { glow.isHidden = isHidden; line.isHidden = isHidden } }
    var strokeEnd: CGFloat = 1 { didSet { glow.strokeEnd = strokeEnd; line.strokeEnd = strokeEnd } }
    var dash: [NSNumber]? { didSet { line.lineDashPattern = dash; glow.lineDashPattern = dash } }
    func style(_ c: CGColor, alpha: CGFloat = 1, glowAlpha: CGFloat = 0.18) {
        line.strokeColor = c.copy(alpha: alpha)
        glow.strokeColor = c.copy(alpha: glowAlpha * alpha)
    }
}

private final class HandLayers {
    let bones: StrokePair
    let jointGlow = CAShapeLayer()
    let joints = CAShapeLayer()
    let root = CALayer()
    init(parent: CALayer) {
        parent.addSublayer(root)
        bones = StrokePair(parent: root, glowWidth: 4.5, lineWidth: 1.0)
        for l in [jointGlow, joints] { l.strokeColor = nil; root.addSublayer(l) }
    }
}

final class HUDView: NSView {
    var ghostStyle: GhostStyle = .fullscreen {
        didSet { guard oldValue != ghostStyle else { return }; relayout(); applyHUD() }
    }
    /// Kamera en-boy oranı (HUDState taşımıyor); yalnız hayaletin sığdırılmasında kullanılır.
    var cameraAspect: CGFloat = 16.0 / 9.0 {
        didSet { guard oldValue != cameraAspect else { return }; relayout(); applyHUD() }
    }
    /// Ekran dışı çizimde imleç yerine kullanılır (görünüm koordinatı, sol-alt orijin).
    var fixedCursor: CGPoint?

    private var hud = HUDState()
    private var status: String?
    private var link: CADisplayLink?
    private var ghostRect = CGRect.zero

    private let ghostRoot = CALayer()
    private let panelBG = CAShapeLayer()
    private let frameLine: StrokePair
    private let hands: [HandLayers]
    private let warn: StrokePair
    private let statusLayer = CATextLayer()

    private let ringRoot = CALayer()
    private let ring: StrokePair
    private let ring2: StrokePair
    private let arc: StrokePair
    private let arrows: StrokePair
    private let flash: StrokePair
    private let dot = CAShapeLayer()
    private let label = CATextLayer()
    private var ringWanted = false
    private var wasClosed = false
    private var labelKey = ""
    private let baseR: CGFloat = 24

    override init(frame: NSRect) {
        let root = CALayer()
        panelBG.fillColor = CGColor(red: 0.02, green: 0.05, blue: 0.07, alpha: 0.45)
        frameLine = StrokePair(parent: ghostRoot, glowWidth: 4, lineWidth: 1)
        ghostRoot.insertSublayer(panelBG, at: 0)
        hands = [HandLayers(parent: ghostRoot), HandLayers(parent: ghostRoot)]
        warn = StrokePair(parent: root, glowWidth: 9, lineWidth: 2.5)
        ring = StrokePair(parent: ringRoot, glowWidth: 5, lineWidth: 1.3)
        ring2 = StrokePair(parent: ringRoot, glowWidth: 5, lineWidth: 1.1)
        arc = StrokePair(parent: ringRoot, glowWidth: 6, lineWidth: 2.2)
        arrows = StrokePair(parent: ringRoot, glowWidth: 4.5, lineWidth: 1.3)
        flash = StrokePair(parent: ringRoot, glowWidth: 6, lineWidth: 2)
        super.init(frame: frame)
        wantsLayer = true
        layer = root
        root.addSublayer(ghostRoot)
        root.addSublayer(warn.glow); root.addSublayer(warn.line)
        root.addSublayer(ringRoot)
        ringRoot.addSublayer(dot)
        ringRoot.addSublayer(label)
        root.addSublayer(statusLayer)
        ghostRoot.opacity = 0
        warn.line.opacity = 0; warn.glow.opacity = 0
        ringRoot.isHidden = true
        label.anchorPoint = CGPoint(x: 0, y: 0.5)
        label.bounds = CGRect(x: 0, y: 0, width: 90, height: 14)
        label.alignmentMode = .left
        statusLayer.anchorPoint = .zero
        statusLayer.alignmentMode = .left
        applyScale(2)
        relayout()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: yaşam döngüsü

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        applyScale(window?.backingScaleFactor ?? 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale(window?.backingScaleFactor ?? 2)
    }

    override func layout() { super.layout(); relayout(); applyHUD() }

    func applyScale(_ s: CGFloat) {
        label.contentsScale = s; statusLayer.contentsScale = s
    }

    // MARK: durum

    func update(hud newHUD: HUDState, status newStatus: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if newHUD != hud { hud = newHUD; applyHUD() }
        if newStatus != status {
            status = newStatus
            statusLayer.isHidden = newStatus == nil
            if let s = newStatus {
                statusLayer.string = NSAttributedString(string: s, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor(white: 1, alpha: 0.42),
                ])
            }
        }
        applyCursor()
    }

    /// Ekran karesi başına: yalnız halka konumu. Kamera hızına değil ekran hızına bağlı.
    @objc private func tick(_ link: CADisplayLink) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyCursor()
        CATransaction.commit()
    }

    func applyCursor() {
        let p: CGPoint
        if let f = fixedCursor { p = f }
        else if let w = window {
            let m = NSEvent.mouseLocation
            p = CGPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
        } else { return }
        let here = bounds.contains(p)
        ringRoot.isHidden = !(ringWanted && here)
        if here { ringRoot.position = p }
        ghostRoot.isHidden = !here
        warn.isHidden = !here
    }

    // MARK: sabit geometri

    private func relayout() {
        let b = bounds
        switch ghostStyle {
        case .fullscreen:
            var w = b.width, h = w / cameraAspect
            if h > b.height { h = b.height; w = h * cameraAspect }
            ghostRect = CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
        case .corner:
            ghostRect = CGRect(x: b.maxX - 24 - 320, y: 24, width: 320, height: 180)
        case .off:
            ghostRect = .zero
        }
        let rounded = CGPath(roundedRect: ghostRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        panelBG.path = ghostStyle == .corner ? rounded : nil
        if ghostStyle == .corner {
            frameLine.path = rounded
            warn.path = rounded
            warn.line.lineWidth = 2; warn.glow.lineWidth = 8
        } else if ghostStyle == .fullscreen {
            frameLine.path = brackets(ghostRect.insetBy(dx: 18, dy: 18), arm: 26)
            warn.path = CGPath(rect: b.insetBy(dx: 2, dy: 2), transform: nil)
            warn.line.lineWidth = 1.5; warn.glow.lineWidth = 16
        } else {
            frameLine.path = nil; warn.path = nil
        }
        frameLine.style(Palette.cyan, alpha: ghostStyle == .corner ? 0.5 : 0.7)
        warn.style(Palette.amber, alpha: 0.85, glowAlpha: 0.22)
        statusLayer.frame = CGRect(x: 16, y: 12, width: 420, height: 16)
        statusLayer.anchorPoint = .zero
        statusLayer.bounds = CGRect(x: 0, y: 0, width: 420, height: 16)
        statusLayer.position = CGPoint(x: 16, y: 12)
    }

    private func brackets(_ r: CGRect, arm: CGFloat) -> CGPath {
        let p = CGMutablePath()
        for (cx, cy, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
                                 (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
            p.move(to: CGPoint(x: cx + sx * arm, y: cy))
            p.addLine(to: CGPoint(x: cx, y: cy))
            p.addLine(to: CGPoint(x: cx, y: cy + sy * arm))
        }
        return p
    }

    // MARK: el hayaleti + kenar uyarısı + halka

    private static let chains: [[Int]] = [
        [0, 1, 2, 3, 4], [0, 5, 6, 7, 8], [0, 9, 10, 11, 12], [0, 13, 14, 15, 16], [0, 17, 18, 19, 20],
        [1, 5, 9, 13, 17], // avuç çevresi (17→0 küçük parmak zincirinden gelir)
    ]

    private func applyHUD() {
        let ghostOn = ghostStyle != .off
        let showGhost = ghostOn && !hud.hands.isEmpty
        fade(ghostRoot, to: showGhost ? (ghostStyle == .corner ? 0.95 : 0.62) : 0)
        fade(warn.line, to: hud.edgeWarning && ghostOn ? 0.9 : 0)
        fade(warn.glow, to: hud.edgeWarning && ghostOn ? 0.9 : 0)
        if !hud.hands.isEmpty {
            for (i, hl) in hands.enumerated() {
                guard i < hud.hands.count, hud.hands[i].points.count == 21 else { hl.root.isHidden = true; continue }
                hl.root.isHidden = false
                drawHand(hl, hud.hands[i])
            }
        }
        applyRing()
    }

    private func gp(_ p: Point) -> CGPoint {
        CGPoint(x: ghostRect.minX + p.x * ghostRect.width, y: ghostRect.maxY - p.y * ghostRect.height)
    }

    private func drawHand(_ hl: HandLayers, _ h: HandHUD) {
        let pts = h.points.map(gp)
        let bones = CGMutablePath()
        for c in Self.chains {
            bones.move(to: pts[c[0]])
            for i in c.dropFirst() { bones.addLine(to: pts[i]) }
        }
        let k = min(max(ghostRect.width / 900, 0.5), 1.2)
        let jr: CGFloat = (h.isPrimary ? 2.3 : 1.8) * k
        let dots = CGMutablePath(), halos = CGMutablePath()
        for p in pts {
            dots.addEllipse(in: CGRect(x: p.x - jr, y: p.y - jr, width: jr * 2, height: jr * 2))
            halos.addEllipse(in: CGRect(x: p.x - jr * 2.2, y: p.y - jr * 2.2, width: jr * 4.4, height: jr * 4.4))
        }
        let c = h.mode == .grabbing ? Palette.amber : Palette.cyan
        hl.bones.path = bones
        hl.bones.style(c, glowAlpha: 0.2)
        hl.bones.line.lineWidth = 1.0 * max(k, 0.7); hl.bones.glow.lineWidth = 4.5 * k
        hl.jointGlow.path = halos; hl.joints.path = dots
        hl.jointGlow.fillColor = c.copy(alpha: 0.3)
        hl.joints.fillColor = Palette.white
        hl.root.opacity = h.isPrimary ? 1 : 0.6
    }

    private func fade(_ l: CALayer, to v: Float) {
        if l.opacity == v { return }
        let from = l.presentation()?.opacity ?? l.opacity
        l.opacity = v
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from; a.toValue = v; a.duration = 0.15
        l.add(a, forKey: "fade")
    }

    private func circle(_ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
    }

    private func applyRing() {
        guard let h = hud.hands.first(where: { $0.isPrimary }) ?? hud.hands.first else {
            ringWanted = false; ringRoot.isHidden = true; wasClosed = false; return
        }
        ringWanted = true
        let pinch = CGFloat(min(max(h.pinch, 0), 1))
        let engaging = h.mode == .engaging
        let r = engaging ? baseR : baseR * (1 - 0.5 * pinch)

        let color: CGColor, alpha: CGFloat
        var text: String?
        switch h.mode {
        case .idle: color = Palette.gray; alpha = 0.55
        case .engaging, .pointing, .zooming: color = Palette.cyan; alpha = 1
        case .scrolling: color = Palette.cyan; alpha = 1; text = "KAYDIR"
        case .pressing: color = Palette.white; alpha = 1
        case .dragging: color = Palette.white; alpha = 1; text = "SÜRÜKLE"
        case .grabbing: color = Palette.amber; alpha = 1; text = "TUT"
        }
        if h.mode == .zooming { text = "ZOOM" }

        ring.path = circle(r)
        ring.style(color, alpha: engaging ? 0.28 : alpha, glowAlpha: 0.16)
        ring.dash = h.mode == .grabbing ? [5, 4] : nil

        arc.isHidden = !engaging
        if engaging {
            let p = CGMutablePath()
            p.addArc(center: .zero, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            arc.path = p
            arc.strokeEnd = CGFloat(min(max(h.engageProgress, 0), 1))
            arc.style(Palette.cyan, glowAlpha: 0.25)
        }

        let zoom = h.mode == .zooming
        ring2.isHidden = !zoom
        var labelX = r + 12
        if zoom {
            ring2.path = circle(r * 1.65)
            ring2.style(Palette.cyan, alpha: 0.65, glowAlpha: 0.14)
            labelX = r * 1.65 + 12
        }

        let sc = h.mode == .scrolling
        arrows.isHidden = !sc
        if sc {
            let p = CGMutablePath()
            for s in [CGFloat(1), -1] {
                p.move(to: CGPoint(x: -5, y: s * (r + 9)))
                p.addLine(to: CGPoint(x: 0, y: s * (r + 14)))
                p.addLine(to: CGPoint(x: 5, y: s * (r + 9)))
            }
            arrows.path = p
            arrows.style(Palette.cyan, glowAlpha: 0.2)
        }

        // merkez noktası
        switch h.mode {
        case .dragging: dot.path = circle(r * 0.55); dot.fillColor = Palette.white.copy(alpha: 0.95)
        case .grabbing: dot.path = circle(2.6); dot.fillColor = Palette.amber
        case .pointing, .scrolling, .zooming: dot.path = circle(1.8); dot.fillColor = Palette.cyan
        case .pressing: dot.path = circle(2.2); dot.fillColor = Palette.white
        default: dot.path = nil
        }

        // tam kapanınca kısa parlama
        let closed = pinch >= 0.97
        if closed && !wasClosed { burst(r: r) }
        if pinch < 0.9 { wasClosed = false } else if closed { wasClosed = true }

        label.isHidden = text == nil
        if let t = text {
            label.position = CGPoint(x: labelX, y: 0)
            let key = t + String(describing: color)
            if key != labelKey {
                labelKey = key
                label.string = NSAttributedString(string: t, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: NSColor(cgColor: color) ?? .white,
                    .kern: 1.6,
                ])
            }
        }
    }

    private func burst(r: CGFloat) {
        flash.path = circle(r)
        flash.style(Palette.white, glowAlpha: 0.3)
        for l in [flash.glow, flash.line] {
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 1; o.toValue = 0
            let s = CABasicAnimation(keyPath: "transform.scale"); s.fromValue = 1; s.toValue = 1.8
            let g = CAAnimationGroup(); g.animations = [o, s]; g.duration = 0.28
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.opacity = 0
            l.add(g, forKey: "burst")
        }
    }
}
