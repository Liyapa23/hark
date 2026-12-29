import AVFoundation
import Speech

/// One dictation. Two copies of Apple's British English model listen at once: one is accurate and gives the
/// final text, the other is quick and only fills the bar while you speak. The quick one is dropped on release,
/// so it does not hold up the final text.
public final class Take: @unchecked Sendable {
    private let final: SpeechTranscriber, finalAnalyzer: SpeechAnalyzer
    private let live: SpeechTranscriber?, liveAnalyzer: SpeechAnalyzer?
    private let finalIn: AsyncStream<AnalyzerInput>, finalFeed: AsyncStream<AnalyzerInput>.Continuation
    private let liveIn: AsyncStream<AnalyzerInput>, liveFeed: AsyncStream<AnalyzerInput>.Continuation
    private var ready: Task<Void, Error>!
    private var text: Task<String, Error>?
    private var liveTask: Task<Void, Never>?
    private let lock = NSLock()
    private var _lastLive = ""
    public var lastLive: String { lock.withLock { _lastLive } }

    init(locale: Locale, format: AVAudioFormat, live wantsLive: Bool) {
        let opts = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
        final = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        finalAnalyzer = SpeechAnalyzer(modules: [final], options: opts)
        if wantsLive {
            let l = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            live = l; liveAnalyzer = SpeechAnalyzer(modules: [l], options: opts)
        } else { live = nil; liveAnalyzer = nil }
        (finalIn, finalFeed) = AsyncStream<AnalyzerInput>.makeStream()
        (liveIn, liveFeed) = AsyncStream<AnalyzerInput>.makeStream()
        ready = Task { [finalAnalyzer, liveAnalyzer] in
            try await finalAnalyzer.prepareToAnalyze(in: format)
            try? await liveAnalyzer?.prepareToAnalyze(in: format)
        }
    }
    public func warmed() async throws { try await ready.value }

    public func begin(onLive: @escaping @Sendable (String) -> Void) {
        text = Task { [final, finalAnalyzer, finalIn, ready] in
            try await ready!.value
            let collect = Task { () throws -> String in
                var s = ""
                for try await r in final.results where r.isFinal { s += String(r.text.characters) }
                return s
            }
            try await finalAnalyzer.start(inputSequence: finalIn)
            return try await collect.value
        }
        guard let live, let liveAnalyzer else { return }
        liveTask = Task { [weak self, liveIn, ready] in
            do {
                try await ready!.value
                let show = Task {
                    var settled = ""
                    for try await r in live.results {
                        let s = String(r.text.characters)
                        if r.isFinal { settled += s }
                        let whole = r.isFinal ? settled : settled + s
                        self?.lock.withLock { self?._lastLive = whole }
                        onLive(whole)
                    }
                }
                try await liveAnalyzer.start(inputSequence: liveIn)
                try await show.value
            } catch { /* the bar just shows no words; the final text does not depend on it */ }
        }
    }

    public func feed(_ b: AVAudioPCMBuffer) { let i = AnalyzerInput(buffer: b); finalFeed.yield(i); if live != nil { liveFeed.yield(i) } }

    /// Final text. If the model ever stalls, the words from the bar are used rather than losing what was said.
    public func finish() async throws -> String {
        finalFeed.finish(); liveFeed.finish()
        Task { [liveAnalyzer] in await liveAnalyzer?.cancelAndFinishNow() }
        guard let text else { return "" }
        let fallback = lastLive
        return try await withThrowingTaskGroup(of: String?.self) { g in
            g.addTask { [finalAnalyzer, ready] in
                try await ready!.value
                try await finalAnalyzer.finalizeAndFinishThroughEndOfInput()
                return try await text.value
            }
            g.addTask { try await Task.sleep(for: .seconds(6)); return nil }
            let first = try await g.next()!
            g.cancelAll()
            if let first { return first }
            await finalAnalyzer.cancelAndFinishNow()
            return fallback
        }
    }
    public func cancel() {
        finalFeed.finish(); liveFeed.finish(); text?.cancel(); liveTask?.cancel()
        Task { [finalAnalyzer, liveAnalyzer] in await finalAnalyzer.cancelAndFinishNow(); await liveAnalyzer?.cancelAndFinishNow() }
    }
}

#if os(macOS)
public let thisDevice = "Mac"
#else
public let thisDevice = "iPhone"
#endif

/// Keeps the next take loaded so a key press never waits for the model.
public final class Recogniser: @unchecked Sendable {
    public init() {}
    public static let locale = Locale(identifier: "en_GB")
    public private(set) var format: AVAudioFormat?
    private var next: Take?, nextHasLive = true
    private let lock = NSLock()

    public enum Problem: LocalizedError {
        case notInstalled, unavailable
        public var errorDescription: String? {
            switch self {
            case .notInstalled: "Apple's British English speech model is not on this \(thisDevice) yet"
            case .unavailable: "Apple's speech model is not available on this \(thisDevice)"
            }
        }
    }

    public static func isInstalled() async -> Bool { await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-GB" } }

    /// Asks macOS to fetch the model from Apple. Only runs when the owner presses the button.
    public static func install() async throws {
        let t = SpeechTranscriber(locale: locale, preset: .transcription)
        try await AssetInventory.assetInstallationRequest(supporting: [t])?.downloadAndInstall()
    }

    public func load(live: Bool) async throws {
        guard SpeechTranscriber.isAvailable else { throw Problem.unavailable }
        guard await Self.isInstalled() else { throw Problem.notInstalled }
        let probe = SpeechTranscriber(locale: Self.locale, preset: .transcription)
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [probe]) else { throw Problem.unavailable }
        format = f
        // Run a moment of silence through, so the first real dictation is as quick as the rest.
        let t = Take(locale: Self.locale, format: f, live: live)
        t.begin { _ in }
        if let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 8000) { b.frameLength = 8000; t.feed(b) }
        _ = try? await t.finish()
        warm(live: live)
    }

    public func warm(live: Bool) {
        guard let format else { return }
        lock.withLock { next = Take(locale: Self.locale, format: format, live: live); nextHasLive = live }
    }

    public func take(live: Bool) -> Take? {
        guard let format else { return nil }
        let t: Take = lock.withLock {
            defer { next = nil }
            if let n = next, nextHasLive == live { return n }
            return Take(locale: Self.locale, format: format, live: live)
        }
        return t
    }
}

/// Changes the microphone's sound into the format the speech model wants, piece by piece.
public final class Resampler {
    private let c: AVAudioConverter
    public init?(from: AVAudioFormat, to: AVAudioFormat) { guard let c = AVAudioConverter(from: from, to: to) else { return nil }; c.primeMethod = .none; self.c = c }
    /// Pass nil once at the end to get the last few milliseconds out.
    public func convert(_ b: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(b?.frameLength ?? 0) * c.outputFormat.sampleRate / c.inputFormat.sampleRate) + 512
        guard let out = AVAudioPCMBuffer(pcmFormat: c.outputFormat, frameCapacity: cap) else { return nil }
        var given = false
        c.convert(to: out, error: nil) { _, status in
            guard let b else { status.pointee = .endOfStream; return nil }
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return b
        }
        return out.frameLength > 0 ? out : nil
    }
}
