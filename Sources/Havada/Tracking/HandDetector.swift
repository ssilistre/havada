// Created by Semih Silistre / https://ssilistre.dev
// Kamera karesi / görüntü → HandFrame. Yalnız ölçer ve dönüştürür; karar vermez.
import CoreGraphics
import CoreVideo
import HavadaCore
import Vision

final class HandDetector {
    private let config: Config
    // Kare başına ayırma yok: istek ve işleyici bir kez kurulur.
    private let request = VNDetectHumanHandPoseRequest()
    private let handler = VNSequenceRequestHandler()

    /// `Joint.rawValue` sırasıyla Vision eklem adları.
    private static let jointNames: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    init(config: Config) {
        self.config = config
        request.maximumHandCount = 2
    }

    func detect(pixelBuffer: CVPixelBuffer, time: Double) -> HandFrame {
        let aspect = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(CVPixelBufferGetHeight(pixelBuffer))
        let ok = (try? handler.perform([request], on: pixelBuffer)) != nil
        return frame(time: time, aspect: aspect, ok: ok)
    }

    func detect(cgImage: CGImage, time: Double) -> HandFrame {
        let aspect = Double(cgImage.width) / Double(cgImage.height)
        let ok = (try? handler.perform([request], on: cgImage)) != nil
        return frame(time: time, aspect: aspect, ok: ok)
    }

    private func frame(time: Double, aspect: Double, ok: Bool) -> HandFrame {
        var hands: [HandObservation] = []
        for obs in (ok ? request.results : nil) ?? [] {
            guard let all = try? obs.recognizedPoints(.all) else { continue }
            var points = [Point](repeating: .zero, count: 21)
            var conf = [Double](repeating: 0, count: 21)
            var low = 0
            for (i, name) in Self.jointNames.enumerated() {
                guard let p = all[name] else { low += 1; continue }
                // Vision: sol-alt orijin, aynalanmamış → çekirdek: sol-üst orijin, aynalanmış.
                points[i] = Point(x: 1 - Double(p.location.x), y: 1 - Double(p.location.y))
                conf[i] = Double(p.confidence)
                if conf[i] < config.minJointConfidence { low += 1 }
            }
            if low >= 15 { continue }
            hands.append(HandObservation(chirality: Self.chirality(obs.chirality), points: points, confidences: conf))
        }
        return HandFrame(time: time, aspect: aspect, hands: hands)
    }

    // Vision, aynalanmamış görüntüde kişinin gerçek elini bildirir (görüntü testiyle doğrulanacak).
    private static func chirality(_ c: VNChirality) -> HavadaCore.Chirality {
        switch c {
        case .left: return .left
        case .right: return .right
        default: return .unknown
        }
    }
}
