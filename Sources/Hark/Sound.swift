import AVFoundation
import HarkCore

/// Recordings of dictations, kept only if the owner asks for it, for 14 days, in a folder only they can read.
final class SoundFile: @unchecked Sendable {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hark/Sound")
    static let days = 14
    let name = UUID().uuidString + ".caf"
    private var file: AVAudioFile?
    private let q = DispatchQueue(label: "hark.sound")
    init?(format: AVAudioFormat) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let f = try? AVAudioFile(forWriting: Self.url(name), settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved) else { return nil }
        file = f; chmod(Self.url(name).path, 0o600)
    }
    static func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
    func write(_ b: AVAudioPCMBuffer) { q.async { try? self.file?.write(from: b) } }
    func close() { q.sync { file = nil } }
    func discard() { close(); try? FileManager.default.removeItem(at: Self.url(name)) }

    /// Removes recordings that are old, or whose history line has gone.
    static func tidy(keeping names: Set<String>) {
        let old = Date(timeIntervalSinceNow: -Double(days) * 86400)
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] where u.pathExtension == "caf" {
            let made = (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            // A brand new file may belong to a dictation that is not in the history yet.
            if made < old || (!names.contains(u.lastPathComponent) && made < Date(timeIntervalSinceNow: -1800)) { try? FileManager.default.removeItem(at: u) }
        }
    }
    /// Runs a recording through the speech model again.
    static func read(_ name: String, with r: Recogniser) async throws -> String {
        guard let fmt = r.format, let take = r.take(live: false) else { return "" }
        let f = try AVAudioFile(forReading: url(name), commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let change = Resampler(from: f.processingFormat, to: fmt) else { return "" }
        take.begin { _ in }
        while f.framePosition < f.length {
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16000) else { break }
            try f.read(into: b, frameCount: 16000); if b.frameLength == 0 { break }; if let o = change.convert(b) { take.feed(o) }
        }
        if let o = change.convert(nil) { take.feed(o) }
        return try await take.finish()
    }
}
