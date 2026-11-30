// Created by Semih Silistre / https://ssilistre.dev
// Tüm ayar sabitleri. Değerler araştırmadan gelen BAŞLANGIÇ değerleridir; gerçek kamerayla ayarlanır.
// "El birimi" = bileşik el ölçeği (`HandFeatures.handScale`); birimi bilek→orta parmak kökü (wrist→middleMCP) uzunluğudur
// ama bileğe bağlı hesaplanmaz; kameraya uzaklıktan bağımsızdır.

public enum PointerMode: String, Sendable { case relative, absolute }

public struct Config: Sendable {
    public init() {}

    // MARK: Devreye girme (Midas dokunuşuna karşı)
    /// Açık avucun devreye girmek için tutulma süresi (sn).
    public var engageHold = 0.35
    /// El bu kadar süre görünmezse son durum korunur (kısa kopma köprüsü, sn).
    public var dropoutGrace = 0.25
    /// El bu kadar süre görünmezse devreden çıkılır, basılı her şey bırakılır (sn).
    public var disengageAfter = 0.8
    /// Eklem güveni bunun altındaysa nokta yok sayılır.
    public var minJointConfidence = 0.3
    /// Zaten geçerli olan elin MCP güveni bu eşiğin altına inene kadar el geçerli kalır (0.3 çevresinde titreyen güven eli kesmesin).
    public var keepJointConfidence = 0.2
    /// Güveni düşük (örtülü) eklemden gelen özellik en çok bu kadar sn son bilinen değerde tutulur; sonra "bilinmiyor"
    /// sayılır (pinch açık, düzlük orta). Hiçbir ölçek tahmini yoksa ölçek süresiz son iyi değerden alınır.
    public var featureHoldMax = 0.4
    /// Bileşik ölçek tahminleri (birim wrist→middleMCP): `scaleMCPFactor` · MCP kırık çizgisi (4 MCP, en-boy düzeltmeli) ve
    /// `scaleChainFactor` · en uzun parmak kemik zinciri (MCP→PIP→DIP→uç). Ölçüm (K1+K2 kayıtları, bilek güvenliyken
    /// bilek→ortaMCP'ye oranlar): MCP çizgisi ortanca 0.72 (p10–p90 0.58–0.89; yandan dönünce 0.32'ye çöker) → 1/0.72 ≈ 1.3;
    /// zincir ortanca ≈1.05–1.14 (p10–p90 0.79–1.22) → 0.9. Üç tahminin en büyüğü alınır; böylece her biri kendi
    /// bakış yönünde kısalsa da ölçek çökmez. Katsayılar tahmini gerçek ölçeğin altında tutar (en büyüğü alınan gürültü yukarı yanlı).
    public var scaleMCPFactor = 1.3
    public var scaleChainFactor = 0.9
    /// Ölçeğin en çok değişim hızı (doğal log birimi/sn: 3.0 ≈ 30 fps'te kare başına ×1.105). Üyeler güvene göre girip
    /// çıkınca ölçek sıçramaz; gerçek yaklaşma/uzaklaşma (≈1.4/sn) izlenir.
    public var scaleMaxRate = 3.0
    /// Bileşik ölçek bunun altındaysa el geçersiz sayılır (çok uzak / hatalı algılama).
    public var minHandScale = 0.03
    /// El kimliği eşlemesinde izin öngörülen konumuna en çok bu uzaklıktaki el bağlanır (kadraj yüksekliği, en-boy düzeltmeli).
    public var matchMaxDistance = 0.25

    // MARK: İmleç
    public var pointerMode = PointerMode.relative
    /// One Euro: durağan titreme için düşür, hızlı harekette gecikme için beta'yı artır.
    public var pointerMinCutoff = 0.8
    public var pointerBeta = 3.0
    public var pointerDCutoff = 2.5
    /// Bu hızın altı (el birimi/sn) gürültü sayılır, One Euro kesim frekansını yükseltmez.
    public var pointerSpeedFloor = 0.6
    /// Göreli kip kazancı: 1 el birimi hareket başına ekran noktası (yavaş → hızlı, sigmoid).
    /// Kullanıcı hız ayarı: göreli kipte `gainSlow` ve `gainFast`'i çarpar (mutlak kipi etkilemez). Menüden seçilir.
    public var pointerSpeed = 1.0
    public var gainSlow = 350.0
    public var gainFast = 900.0
    /// Sigmoid orta noktası (gürültü tabanı `pointerSpeedFloor` üstündeki hız, el birimi/sn) ve dikliği.
    public var gainMidSpeed = 1.0
    public var gainSteepness = 3.0
    /// İmleç hız sınırı (pt/sn): kare başına sıçrama en çok bu değerin 1/30'u kadar olur; artan hareket sonraki karelere kalır.
    public var maxCursorSpeed = 11000.0
    /// Backlash (el birimi): filtrelenmiş avuç, imleci süren çapadan bu kadar uzaklaşana kadar imleç durur;
    /// sonra gecikmesiz izler. Gürültü SD'sinin ~2-3 katı. 0 = kapalı.
    public var pointerBacklash = 0.0065
    /// Backlash çapası sürüklenirken (gerçek hareket) kesim frekansı en az bu kadar olur (Hz); durağan titreme
    /// zaten backlash ile tutulduğundan hareket sırasında gecikmesiz izlenir. Hareket bitince `pointerTrackHold` sn sürer.
    public var pointerTrackCutoff = 4.5
    public var pointerTrackHold = 0.06
    /// Mutlak kip: kadrajın ortadaki bu oranı tüm ekrana eşlenir.
    public var absoluteZone = 0.6
    /// Gecikme telafisi: filtrelenmiş hızla bu kadar ileri tahmin (sn). 0 = kapalı.
    public var prediction = 0.0
    /// Kabuk, imleci hedefe bu zaman sabitiyle yaklaştırır (sn).
    public var glideTau = 0.018
    /// El kadraj kenarına bu kadar yaklaşınca uyarı (normalize).
    public var edgeMargin = 0.06

    // MARK: Pinch (başparmak–parmak ucu mesafesi / el birimi)
    /// Bileşik ölçekle K1: gerçek pinch 0.06–0.4 (ortanca 0.09, kapanıp açılma dahil), rahat el 0.21/0.25/0.26 (p10/ortanca/p90): giriş 0.12, çıkış 0.20.
    public var pinchEnter = 0.12
    public var pinchExit = 0.20
    /// Kapanmanın onay süresi (sn); tek karelik gürültüyü eler.
    public var pinchConfirm = 0.04
    /// Pinch açılmasının onay süresi (sn): `pinchExit` üstünde bu kadar kalmadıkça pinch kapalı sayılır.
    public var pinchReleaseConfirm = 0.06
    /// Pinch mesafesi bu değerin üstündeyken el "açık" sayılır; kapanmanın başlangıcı (çapa zamanı) son bu eşik aşımıdır.
    public var pinchCloseRef = 0.6
    /// Kapanma başlangıcı, `pinchExit` aşımından en fazla bu kadar (sn) geriye çekilir (el hep yarı kapalı durursa çapa eskimesin).
    public var maxCloseSpan = 0.25
    /// true: kısa işaret pinch'i (karar öncesi bırakma) sol tıklar. false: işaret pinch'i yalnız sürükleme başlatır;
    /// tık işaret parmağı dokunuşuyla gelir. Orta parmak pinch'inin sağ tıkı bundan bağımsızdır.
    public var pinchTapClicks = false
    /// Tıklama, pinch başlamadan bu kadar önceki imleç konumuna geri sarılır (sn).
    public var clickRewind = 0.13
    /// Pinch kapalıyken imleç bu kadar oynarsa sürükleme başlar (pt). Pessimistik gürültüde durağan imleç tepe-tepe ≈14 pt
    /// (`PointerMapperTests`): ölü bölge bunun üstünde olmalı, yoksa titreme sürükleme başlatır.
    public var dragDeadzone = 16.0
    /// Pinch hareketsiz bu kadar tutulursa tuş basılı tutma başlar (sn).
    public var pressHold = 0.5
    /// Çift tıklama penceresi (sn) ve yarıçapı (pt).
    public var doubleClickInterval = 0.45
    public var doubleClickRadius = 14.0

    // MARK: Dokunma (işaret parmağını trackpad'e basar gibi indirip kaldırma = sol tık)
    /// Dokunma sinyali `HandFeatures.tapPoint` (işaret ucunun MCP merkezine göre 2B konumu / ölçek). Konumun, `tapWindow`
    /// içindeki en uzak eski örneğinden bu kadar (ölçek birimi) hızla sapması dip sayılır; yönden bağımsız. K1'de 9 dokunuş
    /// 0.3–0.65 sapıyor (zayıf dipler ≈0.12); 0.12 durağan kaymada yanlış tık verdi, 0.15–0.18 yanlış tıksız 8/9 buldu.
    public var tapDrop = 0.15
    /// Dokunma sayılması için dipteki en büyük sapma en az bu kadar olmalı (dip eşiği `tapDrop` ucu ucuna aşılıp gürültüyle dönen
    /// kalan-dönüş/pinch hazırlığı tık vermesin). K1 dokunuşlarının en büyük sapması 0.21/0.27/0.29/0.42/0.46/0.5/0.53/0.54.
    public var tapMinDepth = 0.2
    /// Sapma bu pencerede (sn) olmalı (yavaş taban kayması, el dönmesi dip değil).
    public var tapWindow = 0.13
    /// Dip bu süre (sn) içinde tabana dönmezse tık yok (parmak kıvrılıp kaldı).
    public var tapMaxDuration = 0.3
    /// Dönüş: sapma, en büyük sapmanın `1 - bu` katına inince tık verilir (0.5 → yarı yol, 0.4 → %40 dönünce). K1'de art arda
    /// dokunuşlarda (≈0.17 sn periyot) parmak tam tabana dönmeden yeniden iner: 0.5'te 7, 0.3–0.4'te 9 dokunuş bulundu.
    /// Tıktan sonra dönüşün kalanı yeni dip sayılmaz (tabana doğru hareket), yalnız tabandan uzaklaşma sayılır.
    public var tapReturnFraction = 0.35
    /// Dip sırasında el bu hızı (el birimi/sn) aşarsa dokunma sayılmaz (el hareket ederken parmak oynar).
    public var tapMaxHandSpeed = 0.8
    /// Bir jest bitip (ya da devreye girip) `pointing`'e dönüldükten sonra dokunma bu kadar sn kapalı (el gevşerken parmak aşım yapar).
    public var tapBlockAfterGesture = 0.3

    // MARK: Kaydırma (başparmak–orta parmak pinch'i tutup hareket)
    /// 1 el birimi hareket başına kaydırma pikseli.
    public var scrollGain = 900.0
    /// Kaydırmanın başlaması için gereken hareket (el birimi); altı sağ tıklama sayılır.
    public var scrollDeadzone = 0.08
    /// Atalet sürtünmesi (1/sn) ve durma hızı (px/sn).
    public var momentumFriction = 3.5
    public var momentumStopSpeed = 25.0

    // MARK: Zoom (iki el pinch)
    /// Eller arası mesafe oranının büyütmeye çevrim katsayısı.
    public var zoomGain = 1.0
    /// Eller arası mesafenin alçak geçiren zaman sabiti (sn).
    public var zoomSmoothing = 0.03

    // MARK: Pencere tutma (yumruk)
    /// Parmak düzlüğü (uç–MCP mesafesi / kemik zinciri) bunun altındaysa parmak kıvrık sayılır. Ölçüm (K1+K2, p10/ortanca/p90):
    /// gerçek yumruk 0.55–0.70 (en düz parmak 0.59/0.61/0.68); açık el ve işaret pozu 0.9–1.0.
    public var curlThreshold = 0.75
    /// Düzlük bunun üstündeyse parmak uzanmış sayılır (açık avuç, işaret pozu: işaret 0.97/0.99/1.0; rahat el 0.96–0.98;
    /// K1 5–14 sn rahat poz: işaret 0.92–0.94, diğerleri 0.74–0.82).
    public var extendThreshold = 0.9
    /// Yumruğun onay süresi (sn).
    public var fistConfirm = 0.12
    /// Ölçülemeyen (güvensiz) düzlüğün nötr değeri: kıvrık/uzanmış eşiklerinin ortası.
    public var curlNeutral: Double { (curlThreshold + extendThreshold) / 2 }
    /// Pencere tutarken bırakma, en kıvrık parmak `curlNeutral + bu pay` üstüne çıkınca başlar: nötre düşen (güvensiz) uçlar bırakma sayılmaz.
    public var grabReleaseMargin = 0.05
    /// Yumruğun açıldığını onaylama süresi (sn): tek karelik gürültü pencereyi bırakmaz/fırlatmaz.
    public var releaseConfirm = 0.06
    /// Bırakma hızı, bu pencerenin (sn) tepe el hızından alınır.
    public var throwWindow = 0.12
    /// Yumruk açıldıktan sonra pinch bu kadar süre (sn) yok sayılır (açılan el pinch'e benzer).
    public var pinchBlockAfterRelease = 0.25
    /// Bırakma anındaki el hızı bunu aşarsa fırlatma sayılır (el birimi/sn).
    public var throwSpeed = 3.0
    public var throwUp = WindowCommand.maximize
    public var throwDown = WindowCommand.minimize
    public var throwSide = WindowCommand.close
    /// Fırlatma komutları (küçült/büyüt/kapat) varsayılan KAPALI: hızlı el hareketiyle yanlışlıkla pencere kapanmasın.
    /// Kapalıyken pencere bırakma her zaman komutsuz (`windowRelease(nil)`). Menüden açılır.
    public var throwEnabled = false
}
