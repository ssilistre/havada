// Created by Semih Silistre / https://ssilistre.dev

import Foundation

/// Tek elin tek karedeki geometrik özellikleri. Hepsi ölçekten (kameraya uzaklık) ve en-boy
/// oranından bağımsızdır: mesafeler x farkı `aspect` ile çarpılarak (birim = kadraj yüksekliği)
/// hesaplanır, sonra `handScale`e bölünür.
///
/// BİLEKSİZ: bilek eklemi sık güvensizdir (el kameraya yakın/uzak, kadraj kenarı), bu yüzden hiçbir özellik bileğe
/// bağlı değildir. Ölçek birkaç tahminin en büyüğüdür; avuç çapası 4 MCP merkezidir; parmak durumu kemik zincirinin
/// düzlüğüdür; dokunma sinyali işaret ucunun MCP merkezine göre konumudur.
///
/// Güvenilirlik: yalnız 4 MCP imleç için şarttır (`isValid`). Parmak ucu ya da PIP/DIP düşük güvenliyse (örtülü)
/// ilgili özellik "bilinmiyor"dur: `previous` verilirse son bilinen değerde tutulur
/// (en çok `config.featureHoldMax` sn), yeni jest başlatmaz; sonra nötr değere düşer. Ölçek süresiz tutulur.
public struct HandFeatures: Sendable {
    /// Bileşik el ölçeği, kadraj yüksekliği biriminde. Birim wrist→middleMCP uzunluğudur (eşikler bu birimde),
    /// ama bilekten hesaplanmak zorunda değildir: en çok şu tahminlerin en büyüğü (farklı yönlerde kısalırlar):
    /// wrist→middleMCP (bilek güvenliyse), `scaleMCPFactor` · MCP kırık çizgisi (index→middle→ring→little MCP),
    /// `scaleChainFactor` · en uzun güvenilir parmak kemik zinciri. İz boyunca `scaleMaxRate` ile hız sınırlı; hiçbir
    /// tahmin yoksa son değer. Gürültülüdür; kazançta yumuşatılmış kullan.
    public var handScale = 0.0
    /// `handScale`in yumuşatma/hız sınırı öncesi ham bileşik tahmini (0 = tahmin yok).
    public var rawScale = 0.0
    /// 4 MCP ortalaması (index/middle/ring/little), KAMERA uzayı (0–1, en-boy düzeltmesiz). Bilekten bağımsızdır.
    public var palmCenter = Point.zero
    /// Başparmak ucu–işaret/orta parmak ucu mesafesi / handScale. Küçük = kapalı.
    public var pinchIndex = 0.0
    public var pinchMiddle = 0.0
    /// Parmak düzlüğü: uç–MCP mesafesi / (MCP→PIP→DIP→uç kemik zinciri uzunluğu). ≈1 düz (uzanmış, MCP'den katlı ya da
    /// kameraya doğru kısalmış olsa da), küçük = PIP/DIP bükülü (kıvrık). Ölçekten ve bakış yönünden bağımsızdır.
    public var curlIndex = 0.0, curlMiddle = 0.0, curlRing = 0.0, curlLittle = 0.0
    /// İşaret ucunun 4 MCP merkezine göre konumu / handScale, en-boy düzeltmeli (x sağa, y aşağı, birim handScale).
    /// El ötelemesi bunu değiştirmez; dokunma bu konumun hızlı sapmasıdır (yönden bağımsız).
    public var tapPoint = Point.zero
    /// Dört parmak düzlüğü `config.curlThreshold` altında (pinch durumuna bakmaz; motor ayrıca pinch'in açık olmasını ister).
    public var isFist = false
    /// Dört parmak `config.extendThreshold` üstünde ve başparmak ucu işaret ucundan `config.pinchExit` kadar uzak.
    public var isOpenPalm = false
    /// İşaret parmağı düz (`curlIndex > extendThreshold`) ve işaret ile orta pinch'i açık (`> pinchExit`; ölçülmemişse nötr = açık): devreye girme pozu.
    /// Açık avuç ve işaret pozu ikisi de bu koşulu sağlar.
    public var isEngagePose = false
    /// 4 MCP güveni ≥ `config.minJointConfidence` (daha önce geçerliydi ise ≥ `config.keepJointConfidence`: eşikte titreme olmasın)
    /// ve bileşik ölçek yeterli.
    public var isValid = false
    /// Eşleme için gevşek koşul: 4 MCP ≥ `keepJointConfidence` ve ham bileşik ölçek yeterli. Geçerlilik `previous` ile `isValid`te kesinleşir.
    public var isTrackable = false
    /// Avuç merkezi kadraj kenarına `config.edgeMargin` içinde.
    public var nearEdge = false
    /// `curlIndex` bu karede ölçüldü (işaret MCP/PIP/DIP/uç güvenilir); false ise tutulan değerdir.
    public var indexCurlMeasured = false
    /// `tapPoint` bu karede ölçüldü (işaret ucu + 4 MCP güvenilir); false ise dokunma saymaz.
    public var tapMeasured = false
    /// Pinch bu karede ölçüldü (başparmak + ilgili uç güvenilir); false ise değer tutulan ya da nötr (açık) değerdir.
    public var pinchIndexMeasured = false, pinchMiddleMeasured = false

    /// Her özelliğin son ölçüldüğü an (tutulan değerin yaşı için).
    struct Stamps: Sendable { var pinchIndex = 0.0, pinchMiddle = 0.0, curlIndex = 0.0, curlMiddle = 0.0, curlRing = 0.0, curlLittle = 0.0 }
    var stamps = Stamps()
    /// Bu özelliklerin hesaplandığı kare zamanı (ölçek hız sınırı için).
    var time = 0.0

    /// `previous` yoksa (eşleme öncesi ham hesap) tüm özellikler ham hesaplanır. Varsa güvensiz özellikler
    /// `previous`tan tutulur ve ölçek hız sınırlanır. `time`: kare zamanı (tutma yaşı için).
    public init(_ obs: HandObservation, aspect: Double, config c: Config, previous: HandFeatures? = nil, time: Double = 0) {
        guard obs.points.count == 21, obs.confidences.count == 21 else { return }
        self.time = time
        func d(_ a: Joint, _ b: Joint) -> Double { d(a.rawValue, b.rawValue) }
        func d(_ a: Int, _ b: Int) -> Double {
            let dx = (obs.points[a].x - obs.points[b].x) * aspect, dy = obs.points[a].y - obs.points[b].y
            return (dx * dx + dy * dy).squareRoot()
        }
        func ok(_ j: Joint) -> Bool { obs.confidences[j.rawValue] >= c.minJointConfidence }
        let mcps: [Joint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let mcp = mcps.map { obs[$0] }
        let mcpCenter = Point(x: mcp.map(\.x).reduce(0, +) / 4, y: mcp.map(\.y).reduce(0, +) / 4)
        palmCenter = mcpCenter
        let m = c.edgeMargin
        nearEdge = palmCenter.x < m || palmCenter.x > 1 - m || palmCenter.y < m || palmCenter.y > 1 - m

        let mcpMin = mcps.map { obs.confidences[$0.rawValue] }.min() ?? 0
        let mcpsOK = mcpMin >= c.keepJointConfidence
        // Parmak kemik zinciri: MCP, PIP, DIP, uç (taban eklem indeksi: index 5, middle 9, ring 13, little 17).
        let fingerBase = [Joint.indexMCP.rawValue, Joint.middleMCP.rawValue, Joint.ringMCP.rawValue, Joint.littleMCP.rawValue]
        func chainOK(_ b: Int) -> Bool { (b...(b + 3)).allSatisfy { obs.confidences[$0] >= c.minJointConfidence } }
        func chain(_ b: Int) -> Double { d(b, b + 1) + d(b + 1, b + 2) + d(b + 2, b + 3) }

        // Bileşik ölçek: farklı yönlerde kısalan tahminlerin en büyüğü.
        var est = 0.0
        if ok(.wrist) && ok(.middleMCP) { est = max(est, d(.wrist, .middleMCP)) }
        if mcpsOK { est = max(est, c.scaleMCPFactor * (d(.indexMCP, .middleMCP) + d(.middleMCP, .ringMCP) + d(.ringMCP, .littleMCP))) }
        let chains = fingerBase.filter(chainOK).map(chain)
        if let longest = chains.max() { est = max(est, c.scaleChainFactor * longest) }
        rawScale = est
        // Eşik altı tahmin (el bir noktaya çökmüş: hatalı algılama) tahmin sayılmaz: son değer tutulur.
        if est < max(c.minHandScale, 1e-6) { est = 0 }
        var scale = est
        if let p = previous, p.handScale > 0 {
            let dt = min(time - p.time, c.dropoutGrace)
            if est <= 0 { scale = p.handScale }
            else if dt > 0 {   // hız sınırı: üyeler güvene göre girip çıkınca ölçek sıçramaz
                let f = exp(c.scaleMaxRate * dt)
                scale = min(max(est, p.handScale / f), p.handScale * f)
            }
        }
        handScale = scale
        isTrackable = mcpsOK && rawScale > max(c.minHandScale, 1e-6)
        let confOK = mcpMin >= c.minJointConfidence || (previous?.isValid == true && mcpMin >= c.keepJointConfidence)
        isValid = confOK && scale > max(c.minHandScale, 1e-6)
        guard scale > 1e-6 else { return }

        // Yaş kontrolü: tutulan değer ölçüldüğü andan en çok `featureHoldMax` sonra geçerlidir.
        func held(_ v: Double, _ stamp: Double, neutral: Double) -> (Double, Double) {
            time - stamp <= c.featureHoldMax ? (v, stamp) : (neutral, stamp)
        }
        // Güvensiz uç: önceki iz varsa son bilinen değer tutulur, yoksa (ilk kare) ham okunmaz, nötr değer alınır.
        let pinchOpen = 1.0, curlNeutral = c.curlNeutral
        func pinch(_ tip: Joint, _ prev: Double?, _ prevStamp: Double, _ stamp: inout Double) -> Double {
            if ok(.thumbTip) && ok(tip) { stamp = time; return d(.thumbTip, tip) / scale }
            guard prev != nil else { stamp = -.infinity; return pinchOpen }
            let h = held(prev ?? pinchOpen, prevStamp, neutral: pinchOpen); stamp = h.1; return h.0
        }
        func curl(_ b: Int, _ prev: Double?, _ prevStamp: Double, _ stamp: inout Double) -> Double {
            if chainOK(b) {
                let ch = chain(b)
                if ch > 1e-6 { stamp = time; return min(d(b, b + 3) / ch, 1) }
            }
            guard prev != nil else { stamp = -.infinity; return curlNeutral }
            let h = held(prev ?? curlNeutral, prevStamp, neutral: curlNeutral); stamp = h.1; return h.0
        }
        pinchIndexMeasured = ok(.thumbTip) && ok(.indexTip)
        pinchMiddleMeasured = ok(.thumbTip) && ok(.middleTip)
        let p = previous
        pinchIndex = pinch(.indexTip, p?.pinchIndex, p?.stamps.pinchIndex ?? 0, &stamps.pinchIndex)
        pinchMiddle = pinch(.middleTip, p?.pinchMiddle, p?.stamps.pinchMiddle ?? 0, &stamps.pinchMiddle)
        curlIndex = curl(fingerBase[0], p?.curlIndex, p?.stamps.curlIndex ?? 0, &stamps.curlIndex)
        curlMiddle = curl(fingerBase[1], p?.curlMiddle, p?.stamps.curlMiddle ?? 0, &stamps.curlMiddle)
        curlRing = curl(fingerBase[2], p?.curlRing, p?.stamps.curlRing ?? 0, &stamps.curlRing)
        curlLittle = curl(fingerBase[3], p?.curlLittle, p?.stamps.curlLittle ?? 0, &stamps.curlLittle)
        indexCurlMeasured = chainOK(fingerBase[0])
        tapMeasured = mcpsOK && ok(.indexTip)
        let tip = obs[.indexTip]
        tapPoint = Point(x: (tip.x - mcpCenter.x) * aspect / scale, y: (tip.y - mcpCenter.y) / scale)

        let curls = [curlIndex, curlMiddle, curlRing, curlLittle]
        isFist = curls.allSatisfy { $0 < c.curlThreshold }
        isOpenPalm = curls.allSatisfy { $0 > c.extendThreshold } && pinchIndex > c.pinchExit
        isEngagePose = curlIndex > c.extendThreshold && pinchIndex > c.pinchExit && pinchMiddle > c.pinchExit
    }
}
