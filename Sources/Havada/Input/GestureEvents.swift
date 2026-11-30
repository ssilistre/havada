// Created by Semih Silistre / https://ssilistre.dev
// Belgesiz CGEvent alanlarının TEK yalıtım noktası. macOS 27'de alan numaraları değişirse yalnız burası düzeltilir.
// Kaynak: Mac Mouse Fix (Helper/Core/Touch/GestureScrollSimulator.m, TouchSimulator.m).
//   Kaynaktan doğrulandı: alan 88 (IsContinuous), 99 (scrollPhase), 123 (momentumPhase), tip 29, alan 110 (=8), 113 (büyütme), 132 (faz).
//   Kaynakta sayısal değeri GÖRÜLMEYEN: faz sabitleri (1/2/4 ve momentum 1/2/3) → görev metni + IOHID/CGEventTypes.h bilgisi.
//   macOS 27'de çalıştığı doğrulanmadı (olay gönderilmedi).
import CoreGraphics

enum ScrollPhase: Int64 { case none = 0, began = 1, changed = 2, ended = 4 }
enum MomentumPhase: Int64 { case none = 0, begin = 1, `continue` = 2, end = 3 }
enum GesturePhase: Int64 { case began = 1, changed = 2, ended = 4 }

/// Olayları bir kez kurar, yeniden kullanır (CGEvent.post kopyalar), tik başına ayırma yapmaz.
/// Tek iş parçacığından (InputInjector kuyruğu) kullanılır.
final class GestureEvents {
    private static let fieldScrollPhase = CGEventField(rawValue: 99)!
    private static let fieldMomentumPhase = CGEventField(rawValue: 123)!
    private static let fieldGestureSubtype = CGEventField(rawValue: 110)!
    private static let fieldMagnification = CGEventField(rawValue: 113)!
    private static let fieldGesturePhase = CGEventField(rawValue: 132)!
    private static let gestureEventType = CGEventType(rawValue: 29)!
    private static let zoomSubtype: Int64 = 8

    /// Yedek zoom yolu: 1.0 büyütme = bu kadar piksel Cmd+kaydırma. ponytail: ayar değeri, gerçek uygulamada denenmedi.
    static let commandScrollPixelsPerUnit = 1000.0

    private let scrollEvent: CGEvent?
    private let gestureEvent: CGEvent?
    // Kesirli piksel birikimi (kaybolmaz).
    private var accX = 0.0, accY = 0.0
    private var zoomAcc = 0.0

    init() {
        scrollEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0)
        gestureEvent = CGEvent(source: nil)
        gestureEvent?.type = Self.gestureEventType
    }

    func resetAccumulators() { accX = 0; accY = 0; zoomAcc = 0 }

    /// Fazlı sürekli kaydırma. `dx/dy` dokunmatik gibi: dy > 0 içerik aşağı, dx > 0 içerik sağa.
    /// CGEvent wheel1 > 0 "yukarı kaydır" = içerik aşağı iner; wheel2 > 0 "sola kaydır" = içerik sağa gider.
    /// Yani işaret çevrilmez: wheel1 = dy, wheel2 = dx. (Gönderilen olay doğal kaydırma ayarıyla yeniden çevrilmez.)
    func scroll(dx: Double, dy: Double, phase: ScrollPhase, momentum: MomentumPhase,
                flags: CGEventFlags = [], at p: CGPoint) {
        guard let e = scrollEvent else { return }
        accX += dx; accY += dy
        let ix = accX.rounded(.towardZero), iy = accY.rounded(.towardZero)
        accX -= ix; accY -= iy
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(iy))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(ix))
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(iy / 10))
        e.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(ix / 10))
        e.setIntegerValueField(Self.fieldScrollPhase, value: phase.rawValue)
        e.setIntegerValueField(Self.fieldMomentumPhase, value: momentum.rawValue)
        e.flags = flags
        e.location = p
        e.post(tap: .cghidEventTap)
        if phase == .ended || momentum == .end { accX = 0; accY = 0 }
    }

    /// Büyütme jesti (tip 29, alt tip 8). `magnification`: +0.02 = %2 yakınlaş.
    func magnify(_ magnification: Double, phase: GesturePhase, at p: CGPoint) {
        guard let e = gestureEvent else { return }
        e.setIntegerValueField(Self.fieldGestureSubtype, value: Self.zoomSubtype)
        e.setIntegerValueField(Self.fieldGesturePhase, value: phase.rawValue)
        e.setDoubleValueField(Self.fieldMagnification, value: magnification)
        e.location = p
        e.post(tap: .cghidEventTap)
    }

    /// Yedek zoom: Cmd bayraklı, fazsız piksel kaydırma (dy > 0 yakınlaş). Tüm alan numaraları genel API.
    func commandScrollZoom(_ magnification: Double, at p: CGPoint) {
        zoomAcc += magnification * Self.commandScrollPixelsPerUnit
        let iy = zoomAcc.rounded(.towardZero)
        guard iy != 0, let e = scrollEvent else { return }
        zoomAcc -= iy
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(iy))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(iy / 10))
        e.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
        e.setIntegerValueField(Self.fieldScrollPhase, value: ScrollPhase.none.rawValue)
        e.setIntegerValueField(Self.fieldMomentumPhase, value: MomentumPhase.none.rawValue)
        e.flags = .maskCommand
        e.location = p
        e.post(tap: .cghidEventTap)
        e.flags = []
    }
}
