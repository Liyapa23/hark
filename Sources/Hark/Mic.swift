import AVFoundation
import CoreAudio
import Synchronization

struct MicDevice: Identifiable, Hashable { let id: String; let name: String }

/// The microphone. It is only open while you are dictating.
final class Mic: @unchecked Sendable {
    /// Audio arrives on a real-time thread that must never wait, so it goes through a small fixed ring.
    private final class Ring: @unchecked Sendable {
        let size = 1 << 19
        let data: UnsafeMutablePointer<Float>
        let written = Atomic<Int>(0), read = Atomic<Int>(0)
        init() { data = .allocate(capacity: size); data.initialize(repeating: 0, count: size) }
        deinit { data.deallocate() }
    }

    private let q = DispatchQueue(label: "hark.mic", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var ring = Ring()
    private var wake: DispatchSourceUserDataAdd?
    private var hw: AVAudioFormat?
    private var converter: Resampler?
    private var target: AVAudioFormat?
    private var sink: ((AVAudioPCMBuffer) -> Void)?
    private var onLevel: ((Float) -> Void)?
    private var observer: NSObjectProtocol?
    private var stale = true
    private var loudest: Float = 0, recent: [(Double, Float)] = [], frames = 0
    private var startAsked: CFAbsoluteTime = 0
    private var firstAudio: CFAbsoluteTime?
    private var pending: (() -> Void)?   // a stop still waiting for the last word
    var deviceUID: String? { didSet { if oldValue != deviceUID { q.async { self.stale = true } } } }
    /// Called when the microphone disappears and cannot be reopened.
    var onLost: ((String) -> Void)?

    enum Problem: LocalizedError { case none, failed(String)
        var errorDescription: String? { switch self { case .none: "No microphone found"; case .failed(let s): "The microphone did not start (\(s))" } } }

    static func devices() -> [MicDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.map { MicDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Sets everything up without opening the microphone.
    func prepare() { q.async { if self.stale { try? self.build() } } }

    func start(format: AVAudioFormat, level: @escaping (Float) -> Void, sink: @escaping (AVAudioPCMBuffer) -> Void, failed: @escaping (Error) -> Void) {
        let asked = CFAbsoluteTimeGetCurrent()
        q.async {
            self.drain()   // anything still in the ring belongs to the dictation before
            self.flush()
            self.pending?(); self.pending = nil
            self.target = format; self.sink = sink; self.onLevel = level
            self.loudest = 0; self.recent = []; self.frames = 0; self.startAsked = asked; self.firstAudio = nil
            do {
                if self.stale || self.engine == nil { try self.build() }
                self.converter = self.makeConverter()
                if self.engine?.isRunning != true {
                    self.ring.read.store(self.ring.written.load(ordering: .acquiring), ordering: .releasing)
                    do { try self.engine!.start() } catch {   // the device may have changed while we were idle: rebuild once
                        try self.build(); self.converter = self.makeConverter(); try self.engine!.start()
                    }
                }
            } catch { self.sink = nil; failed(error is Problem ? error : Problem.failed(error.localizedDescription)) }
        }
    }

    /// Waits for the end of the last word (never more than about 0.2 s), then closes the microphone.
    /// If a new dictation starts meanwhile, it takes the open microphone over and this one ends at once.
    func stop(waitForLastWord: Bool, done: @escaping (_ seconds: Double, _ loudest: Float, _ openMs: Int) -> Void) {
        let asked = CFAbsoluteTimeGetCurrent()
        q.async { [self] in
            let mine = startAsked
            let report = { [self] in
                done(Double(frames) / (hw?.sampleRate ?? 48000), loudest, firstAudio.map { Int(($0 - startAsked) * 1000) } ?? -1)
            }
            pending = report
            func check() {
                guard mine == startAsked, pending != nil else { return }
                drain()
                let now = CFAbsoluteTimeGetCurrent()
                let tail = recent.filter { now - $0.0 < 0.07 }.map(\.1).max() ?? 0
                let quiet = tail < max(0.004, loudest * 0.12)
                if waitForLastWord, now - asked < 0.02 || (!quiet && now - asked < 0.2) { q.asyncAfter(deadline: .now() + 0.01) { check() }; return }
                engine?.stop(); drain(); flush()
                sink = nil; onLevel = nil; pending = nil
                report()
                engine?.prepare()
            }
            check()
        }
    }

    // MARK: Everything below runs on `q`

    private func build() throws {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine?.stop(); wake?.cancel()
        let e = AVAudioEngine(), input = e.inputNode
        if let uid = deviceUID, var dev = Self.audioDevice(uid) {
            AudioUnitSetProperty(input.audioUnit!, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { engine = nil; throw Problem.none }
        let ring = Ring(), w = DispatchSource.makeUserDataAddSource(queue: q)
        w.setEventHandler { [weak self] in self?.drain() }
        w.resume()
        let node = AVAudioSinkNode { _, count, list -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            let n = Int(count), at = ring.written.load(ordering: .relaxed), ch = bufs.count
            guard ch > 0 else { return noErr }
            for i in 0..<n {
                var v: Float = 0
                for b in bufs { if let p = b.mData?.assumingMemoryBound(to: Float.self) { v += p[i * Int(b.mNumberChannels)] } }
                ring.data[(at + i) & (ring.size - 1)] = v / Float(ch)
            }
            ring.written.store(at + n, ordering: .releasing)
            w.add(data: 1)
            return noErr
        }
        e.attach(node); e.connect(input, to: node, format: f)
        e.prepare()
        self.ring = ring; wake = w; hw = AVAudioFormat(standardFormatWithSampleRate: f.sampleRate, channels: 1); engine = e; stale = false
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
            self?.q.async { self?.deviceChanged() }
        }
    }

    private func deviceChanged() {
        stale = true
        guard sink != nil else { return }
        do { drain(); flush(); try build(); converter = makeConverter(); try engine!.start() }
        catch { onLost?("The microphone was unplugged") }
    }

    private func makeConverter() -> Resampler? {
        guard let hw, let target else { return nil }
        return Resampler(from: hw, to: target)
    }

    private func drain() {
        let w = ring.written.load(ordering: .acquiring); var r = ring.read.load(ordering: .relaxed)
        if w - r > ring.size { r = w - ring.size }
        guard w > r, let hw, let b = AVAudioPCMBuffer(pcmFormat: hw, frameCapacity: AVAudioFrameCount(w - r)) else { return }
        let n = w - r, out = b.floatChannelData![0]; var sum: Float = 0
        for i in 0..<n { let v = ring.data[(r + i) & (ring.size - 1)]; out[i] = v; sum += v * v }
        b.frameLength = AVAudioFrameCount(n)
        ring.read.store(w, ordering: .releasing)
        guard sink != nil else { return }
        let now = CFAbsoluteTimeGetCurrent(), rms = (sum / Float(n)).squareRoot()
        if firstAudio == nil { firstAudio = now }
        frames += n; loudest = max(loudest, rms); recent.append((now, rms)); if recent.count > 40 { recent.removeFirst(20) }
        onLevel?(rms)
        convert(b)
    }

    private func convert(_ b: AVAudioPCMBuffer?) { if let out = converter?.convert(b) { sink?(out) } }
    private func flush() { if sink != nil { convert(nil) }; converter = nil }

    private static func audioDevice(_ uid: String) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size), u = uid as CFString
        let st = withUnsafeMutablePointer(to: &u) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<CFString>.size), $0, &size, &id) }
        return st == noErr && id != 0 ? id : nil
    }
}

/// Changes the microphone's sound into the format the speech model wants, piece by piece.
final class Resampler {
    private let c: AVAudioConverter
    init?(from: AVAudioFormat, to: AVAudioFormat) { guard let c = AVAudioConverter(from: from, to: to) else { return nil }; c.primeMethod = .none; self.c = c }
    /// Pass nil once at the end to get the last few milliseconds out.
    func convert(_ b: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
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
