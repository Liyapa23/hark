import AVFoundation
import Speech

/// One dictation. Two copies of Apple's British English model listen at once: one is accurate and gives the
/// final text, the other is quick and only fills the bar while you speak. The quick one is dropped on release,
/// so it does not hold up the final text.
final class Take: @unchecked Sendable {
    private let final: SpeechTranscriber, finalAnalyzer: SpeechAnalyzer
    private let live: SpeechTranscriber?, liveAnalyzer: SpeechAnalyzer?
    private let finalIn: AsyncStream<AnalyzerInput>, finalFeed: AsyncStream<AnalyzerInput>.Continuation
    private let liveIn: AsyncStream<AnalyzerInput>, liveFeed: AsyncStream<AnalyzerInput>.Continuation
    private var ready: Task<Void, Error>!
    private var text: Task<String, Error>?
    private var liveTask: Task<Void, Never>?
    private let lock = NSLock()
    private var _lastLive = ""
    var lastLive: String { lock.withLock { _lastLive } }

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
    func warmed() async throws { try await ready.value }

    func begin(onLive: @escaping @Sendable (String) -> Void) {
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

    func feed(_ b: AVAudioPCMBuffer) { let i = AnalyzerInput(buffer: b); finalFeed.yield(i); if live != nil { liveFeed.yield(i) } }

    /// Final text. If the model ever stalls, the words from the bar are used rather than losing what was said.
    func finish() async throws -> String {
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
    func cancel() {
        finalFeed.finish(); liveFeed.finish(); text?.cancel(); liveTask?.cancel()
        Task { [finalAnalyzer, liveAnalyzer] in await finalAnalyzer.cancelAndFinishNow(); await liveAnalyzer?.cancelAndFinishNow() }
    }
}

/// Keeps the next take loaded so a key press never waits for the model.
final class Recogniser: @unchecked Sendable {
    static let locale = Locale(identifier: "en_GB")
    private(set) var format: AVAudioFormat?
    private var next: Take?, nextHasLive = true
    private let lock = NSLock()

    enum Problem: LocalizedError {
        case notInstalled, unavailable
        var errorDescription: String? {
            switch self {
            case .notInstalled: "Apple's British English speech model is not on this Mac yet"
            case .unavailable: "Apple's speech model is not available on this Mac"
            }
        }
    }

    static func isInstalled() async -> Bool { await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-GB" } }

    /// Asks macOS to fetch the model from Apple. Only runs when the owner presses the button.
    static func install() async throws {
        let t = SpeechTranscriber(locale: locale, preset: .transcription)
        try await AssetInventory.assetInstallationRequest(supporting: [t])?.downloadAndInstall()
    }

    func load(live: Bool) async throws {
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

    func warm(live: Bool) {
        guard let format else { return }
        lock.withLock { next = Take(locale: Self.locale, format: format, live: live); nextHasLive = live }
    }

    func take(live: Bool) -> Take? {
        guard let format else { return nil }
        let t: Take = lock.withLock {
            defer { next = nil }
            if let n = next, nextHasLive == live { return n }
            return Take(locale: Self.locale, format: format, live: live)
        }
        return t
    }
}
