// Created by Semih Silistre / https://ssilistre.dev
import CoreGraphics
import Foundation
import HavadaCore
import ImageIO

/// `Havada --detect-image <yol>`: görüntüde el arar, HandFrame'i JSON basar. Çıkış kodu döndürür.
/// 0 tamam · 2 dosya okunamadı · 3 el yok.
func detectImageCommand(path: String) -> Int32 {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        FileHandle.standardError.write(Data("Görüntü okunamadı: \(path)\n".utf8))
        return 2
    }
    let detector = HandDetector(config: Config())
    let frame = detector.detect(cgImage: image, time: 0)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(frame) { print(String(decoding: data, as: UTF8.self)) }
    if frame.hands.isEmpty {
        FileHandle.standardError.write(Data("El bulunamadı.\n".utf8))
        return 3
    }
    var ms: [Double] = []
    for _ in 0..<100 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = detector.detect(cgImage: image, time: 0)
        ms.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
    }
    ms.sort()
    let line = String(format: "Vision (durağan görüntü, 100 tekrar): ortanca %.2f ms, p95 %.2f ms\n", ms[49], ms[94])
    FileHandle.standardError.write(Data(line.utf8))
    return 0
}
