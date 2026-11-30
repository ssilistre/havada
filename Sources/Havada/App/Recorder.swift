// Created by Semih Silistre / https://ssilistre.dev
// El izi kaydı: her HandFrame bir JSON satırı. Yazma ayrı seri kuyrukta, arabellekli; yakalama kuyruğu beklemez.
// Görüntü kaydedilmez, yalnız 21 nokta.
import Foundation
import HavadaCore
import os

final class Recorder: @unchecked Sendable {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Havada/kayitlar", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "havada.recorder", qos: .utility)
    private let active = OSAllocatedUnfairLock(initialState: false)
    // --- yalnız `queue` üzerinde ---
    private var file: FileHandle?
    private var buffer = Data()
    private let encoder = JSONEncoder()

    var isRecording: Bool { active.withLock { $0 } }

    /// Başarısızsa false.
    @discardableResult func start() -> Bool {
        guard !isRecording else { return true }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = Self.directory.appendingPathComponent("kayit-\(f.string(from: Date())).jsonl")
        do {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return false }
            let h = try FileHandle(forWritingTo: url)
            queue.sync { file = h; buffer.removeAll(keepingCapacity: true) }
            active.withLock { $0 = true }
            return true
        } catch { return false }
    }

    /// Yakalama kuyruğundan çağrılır; kayıt kapalıyken tek kilit okuması.
    func write(_ frame: HandFrame) {
        guard isRecording else { return }
        queue.async { [self] in
            guard file != nil, let line = try? encoder.encode(frame) else { return }
            buffer.append(line)
            buffer.append(0x0A)
            if buffer.count >= 64 * 1024 { flush() }
        }
    }

    func stop() {
        active.withLock { $0 = false }
        queue.sync {
            flush()
            try? file?.close()
            file = nil
        }
    }

    private func flush() {
        guard !buffer.isEmpty else { return }
        try? file?.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
