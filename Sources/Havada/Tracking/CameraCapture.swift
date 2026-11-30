// Created by Semih Silistre / https://ssilistre.dev
// Düşük gecikmeli kamera yakalama. Kare tutulmaz; geç kalan kare atılır.
import AVFoundation
import CoreMedia
import os

struct CameraDevice {
    let id: String
    let name: String
    let maxFrameRate: Double
}

enum CameraError: Error { case noDevice, noFormat, input, notRunning }

final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Yakalama kuyruğunda çağrılır. İkinci parametre: yakalanma anı (sn, host saati).
    var onFrame: ((CVPixelBuffer, Double) -> Void)?
    /// Oturum hatası ya da kamera çıkarılması (herhangi bir iş parçacığında çağrılır).
    var onFailure: ((String) -> Void)?
    private(set) var activeDescription = ""
    private let activeID = OSAllocatedUnfairLock(initialState: "")

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "havada.capture", qos: .userInteractive)

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            self?.onFailure?("oturum hatası")
        }
        nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil) { [weak self] n in
            guard let self, (n.object as? AVCaptureDevice)?.uniqueID == activeID.withLock({ $0 }) else { return }
            onFailure?("kamera çıkarıldı")
        }
    }

    private static func discovery() -> AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified)
    }

    private static func fps(_ d: AVCaptureDevice) -> Double {
        d.formats.flatMap { $0.videoSupportedFrameRateRanges }.map(\.maxFrameRate).max() ?? 0
    }

    static func devices() -> [CameraDevice] {
        discovery().devices.map { CameraDevice(id: $0.uniqueID, name: $0.localizedName, maxFrameRate: fps($0)) }
    }

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video, completionHandler: completion)
    }

    func start(deviceID: String?) throws {
        let all = Self.discovery().devices
        guard let device = deviceID.flatMap({ id in all.first { $0.uniqueID == id } })
            ?? all.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? all.first
        else { throw CameraError.noDevice }
        let (format, fps) = try Self.bestFormat(device)

        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration(); throw CameraError.input
        }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()

        try device.lockForConfiguration()
        device.activeFormat = format
        let d = CMTime(value: 1, timescale: CMTimeScale(fps))
        device.activeVideoMinFrameDuration = d
        device.activeVideoMaxFrameDuration = d
        device.unlockForConfiguration()
        // Center Stage uygulama tarafından kapatılır (kullanıcının genel ayarı değişmez).
        if AVCaptureDevice.isCenterStageEnabled { AVCaptureDevice.centerStageControlMode = .app; AVCaptureDevice.isCenterStageEnabled = false }

        let dim = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        activeDescription = "\(device.localizedName) \(dim.width)×\(dim.height) @\(Int(fps))"
        activeID.withLock { $0 = device.uniqueID }
        session.startRunning()
        if !session.isRunning { throw CameraError.notRunning }
    }

    func stop() { session.stopRunning() }

    /// En yüksek kare hızı (≤120); eşitlikte 1280×720'ye en yakın; 640×480 altı seçilmez.
    private static func bestFormat(_ d: AVCaptureDevice) throws -> (AVCaptureDevice.Format, Double) {
        var best: (f: AVCaptureDevice.Format, fps: Double, dist: Int)?
        for f in d.formats {
            let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            if dim.width < 640 || dim.height < 480 { continue }
            let fps = min(120, f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
            let dist = abs(Int(dim.width) - 1280) + abs(Int(dim.height) - 720)
            if best == nil || fps > best!.fps || (fps == best!.fps && dist < best!.dist) { best = (f, fps, dist) }
        }
        guard let b = best else { throw CameraError.noFormat }
        return (b.f, b.fps)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pb, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
    }
}
