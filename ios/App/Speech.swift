import AVFoundation
import HarkCore

/// One piece of listening, from start to finished text.
protocol Hearing: AnyObject {
    var soFar: String { get }
    func begin(onLive: @escaping @Sendable (String) -> Void)
    func feed(_ b: AVAudioPCMBuffer)
    func finish() async throws -> String
    func cancel()
}
/// Whatever turns sound into words.
protocol SpeechMaker: AnyObject {
    var format: AVAudioFormat? { get }
    var pretends: Bool { get }
    func load() async throws
    func install() async throws
    func warm()
    func take() -> Hearing?
}

/// Apple's British English model, on this iPhone, through HarkCore.
final class AppleSpeech: SpeechMaker {
    private let r = Recogniser()
    let pretends = false
    var format: AVAudioFormat? { r.format }
    func load() async throws { try await r.load(live: true) }
    func install() async throws { try await Recogniser.install() }
    func warm() { r.warm(live: true) }
    func take() -> Hearing? { r.take(live: true).map(One.init) }
    private final class One: Hearing {
        let t: Take
        init(_ t: Take) { self.t = t }
        var soFar: String { t.lastLive }
        func begin(onLive: @escaping @Sendable (String) -> Void) { t.begin(onLive: onLive) }
        func feed(_ b: AVAudioPCMBuffer) { t.feed(b) }
        func finish() async throws -> String { try await t.finish() }
        func cancel() { t.cancel() }
    }
}

#if DEBUG
/// Fixed words instead of real speech, so the whole journey can be tried in the simulator. Launch with -pretend.
final class PretendSpeech: SpeechMaker {
    static let script = "Um, thanks for today. I'll send the plan over on Friday, and we can go through the the numbers then."
    let pretends = true
    let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)
    func load() async throws {}
    func install() async throws {}
    func warm() {}
    func take() -> Hearing? { One() }
    private final class One: Hearing {
        private(set) var soFar = ""
        private var going: Task<Void, Never>?
        func begin(onLive: @escaping @Sendable (String) -> Void) {
            going = Task { @MainActor [weak self] in
                for w in PretendSpeech.script.split(separator: " ") {
                    try? await Task.sleep(for: .milliseconds(260))
                    guard let self, !Task.isCancelled else { return }
                    self.soFar += (self.soFar.isEmpty ? "" : " ") + w; onLive(self.soFar)
                }
            }
        }
        func feed(_ b: AVAudioPCMBuffer) {}
        func finish() async throws -> String { going?.cancel(); try await Task.sleep(for: .milliseconds(400)); return PretendSpeech.script }
        func cancel() { going?.cancel() }
    }
}
#endif
