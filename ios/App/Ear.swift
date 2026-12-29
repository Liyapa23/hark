import AVFoundation
import HarkCore

/// Collects the sound of one dictation. If the speech model is still loading, the sound waits here so no words are lost.
final class Catch {
    private let lock = NSLock()
    private var waiting: [AVAudioPCMBuffer] = []
    private var to: Hearing?, format: AVAudioFormat?
    private var shaper: Resampler?, from: AVAudioFormat?
    private(set) var loudest: Float = 0
    private(set) var seconds = 0.0
    private(set) var pieces = 0

    /// Runs on the sound thread.
    func add(_ b: AVAudioPCMBuffer, loud: Float) {
        lock.lock(); defer { lock.unlock() }
        loudest = max(loudest, loud); seconds += Double(b.frameLength) / b.format.sampleRate; pieces += 1
        if to == nil { waiting.append(b) } else { pass(b) }
    }
    func connect(_ h: Hearing, format f: AVAudioFormat) {
        lock.lock(); defer { lock.unlock() }
        to = h; format = f
        waiting.forEach(pass); waiting = []
    }
    /// The last few milliseconds still inside the converter.
    func flush() { lock.lock(); defer { lock.unlock() }; if let last = shaper?.convert(nil) { to?.feed(last) }; shaper = nil; from = nil }
    private func pass(_ b: AVAudioPCMBuffer) {
        guard let to, let format else { return }
        if b.format == format { to.feed(b); return }
        // Headphones coming or going can change the microphone's format in the middle.
        if shaper == nil || from != b.format { shaper = Resampler(from: b.format, to: format); from = b.format }
        if let out = shaper?.convert(b) { to.feed(out) }
    }
}

/// The microphone. While it is open but nothing is being dictated, every piece of sound is thrown away as it arrives.
final class Ear {
    private let engine = AVAudioEngine()
    private let q = DispatchQueue(label: "hark.ear", qos: .userInitiated)
    private let lock = NSLock()
    private var _into: Catch?
    private var wanted = false, tapped = false
    var into: Catch? { get { lock.withLock { _into } } set { lock.withLock { _into = newValue } } }
    /// In the simulator's pretend mode there is no microphone, only a made-up level.
    var pretends = false
    private var player: AVAudioPlayerNode?
    private var fake: DispatchSourceTimer?

    var onLevel: ((Float) -> Void)?
    var onLost: ((String) -> Void)?
    var onInterrupted: (() -> Void)?
    var onResumed: (() -> Void)?

    init() {
        let c = NotificationCenter.default, s = AVAudioSession.sharedInstance()
        c.addObserver(forName: AVAudioSession.interruptionNotification, object: s, queue: .main) { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let t = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if t == .began { self.q.async { self.wanted = false; self.halt() }; self.onInterrupted?() } else { self.onResumed?() }
        }
        c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in self?.q.async { self?.restart() } }
        c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: s, queue: nil) { [weak self] _ in self?.q.async { self?.restart() } }
    }

    func open() {
        q.async { [self] in
            wanted = true
            do { try begin() } catch { wanted = false; halt(); lost(error) }
        }
    }
    func close() {
        q.async { [self] in
            wanted = false; halt()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func begin() throws {
        guard !engine.isRunning else { return }
        let s = AVAudioSession.sharedInstance()
        if pretends { try s.setCategory(.playback, options: .mixWithOthers); try s.setActive(true); try pretend(); return }
        // Mixing lets music carry on. Bluetooth headphones keep their good sound, and the iPhone's own microphone is used.
        try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try s.setActive(true)
        let input = engine.inputNode, f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw NSError(domain: "Hark", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone was found"]) }
        if tapped { input.removeTap(onBus: 0) }
        input.installTap(onBus: 0, bufferSize: 2048, format: f) { [weak self] b, _ in self?.arrived(b) }
        tapped = true
        engine.prepare(); try engine.start()
    }
    private func arrived(_ b: AVAudioPCMBuffer) {
        guard let c = into else { return }   // not dictating: nothing is kept, not even the level
        var loud: Float = 0
        if let d = b.floatChannelData?[0], b.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
            loud = (sum / Float(b.frameLength)).squareRoot()
        }
        c.add(b, loud: loud); onLevel?(loud)
    }
    private func halt() {
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        fake?.cancel(); fake = nil; player?.stop(); engine.stop()
    }
    /// Headphones were plugged in, taken out or switched. Carry on with the new microphone.
    private func restart() {
        guard wanted else { return }
        halt()
        do { try begin() } catch {
            // The system can need a moment to settle on the new one.
            q.asyncAfter(deadline: .now() + 0.4) { [self] in
                guard wanted, !engine.isRunning else { return }
                do { try begin() } catch { wanted = false; halt(); lost(error) }
            }
        }
    }
    private func lost(_ e: Error) {
        let why = AVAudioApplication.shared.recordPermission == .denied ? "Hark is not allowed to use the microphone" : "The microphone could not be opened"
        DispatchQueue.main.async { self.onLost?(why) }
    }

    /// Plays silence so iOS treats the app as busy with sound, and makes up a moving level.
    private func pretend() throws {
        let p = player ?? AVAudioPlayerNode(), f = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        if player == nil { engine.attach(p); engine.connect(p, to: engine.mainMixerNode, format: f); player = p }
        try engine.start()
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 44100)!; b.frameLength = 44100
        p.scheduleBuffer(b, at: nil, options: .loops); p.play()
        let t = DispatchSource.makeTimerSource(queue: q); var n = 0.0
        t.schedule(deadline: .now(), repeating: 0.08)
        t.setEventHandler { [weak self] in
            guard let self, let c = self.into else { return }
            n += 1; let l = Float(0.03 + 0.05 * abs(sin(n * 0.7) * cos(n * 0.23)))
            let piece = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 3528)!; piece.frameLength = 3528
            c.add(piece, loud: l); self.onLevel?(l)
        }
        t.resume(); fake = t
    }
}

/// Two short, soft notes for start and stop, made here rather than taken from a sound file.
final class Chime {
    private var up: AVAudioPlayer?, down: AVAudioPlayer?
    init() { up = Self.make(from: 520, to: 700); down = Self.make(from: 700, to: 520) }
    func start() { up?.currentTime = 0; up?.play() }
    func stop() { down?.currentTime = 0; down?.play() }
    private static func make(from a: Double, to b: Double) -> AVAudioPlayer? {
        let rate = 22050.0, n = Int(rate * 0.13); var pcm = Data(), phase = 0.0
        for i in 0..<n {
            let t = Double(i) / Double(n), hz = t < 0.45 ? a : b
            phase += 2 * .pi * hz / rate
            let shape = min(1, t * 18) * pow(1 - t, 1.6)
            withUnsafeBytes(of: Int16(sin(phase) * shape * 7000).littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data("RIFF".utf8)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        u32(36 + pcm.count); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(Int(rate)); u32(Int(rate) * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(pcm.count); d.append(pcm)
        return try? AVAudioPlayer(data: d)
    }
}
