import AVFoundation
import CoreAudio
import HarkCore
import Observation

/// The sound of the other people on a call, taken from the Mac's own output. Nothing joins the call.
final class ComputerSound: @unchecked Sendable {
    private var tap = AudioObjectID(kAudioObjectUnknown), box = AudioObjectID(kAudioObjectUnknown), proc: AudioDeviceIOProcID?
    private let q = DispatchQueue(label: "hark.computer-sound", qos: .userInitiated)
    private(set) var format: AVAudioFormat?
    struct Trouble: LocalizedError { let step: String, code: OSStatus; var errorDescription: String? { "The Mac did not share its sound (\(step) \(code))" } }

    func start(_ got: @escaping (AVAudioPCMBuffer) -> Void) throws {
        func ok(_ s: OSStatus, _ step: String) throws { if s != noErr { stop(); throw Trouble(step: step, code: s) } }
        let d = CATapDescription(monoGlobalTapButExcludeProcesses: Self.ourselves()); d.isPrivate = true; d.muteBehavior = .unmuted; d.name = "Hark meeting notes"
        try ok(AudioHardwareCreateProcessTap(d, &tap), "tap")
        var a = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var f = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try ok(AudioObjectGetPropertyData(tap, &a, 0, nil, &n, &f), "format")
        guard let fmt = AVAudioFormat(streamDescription: &f) else { stop(); throw Trouble(step: "format", code: -1) }
        format = fmt
        let about: [String: Any] = [kAudioAggregateDeviceNameKey: "Hark meeting notes", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
                                    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]]
        try ok(AudioHardwareCreateAggregateDevice(about as CFDictionary, &box), "device")
        try ok(AudioDeviceCreateIOProcIDWithBlock(&proc, box, q) { _, list, _, _, _ in
            guard let b = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: list, deallocator: nil), b.frameLength > 0, let c = b.copy() as? AVAudioPCMBuffer else { return }
            got(c)
        }, "reader")
        try ok(AudioDeviceStart(box, proc), "start")
    }
    func stop() {
        if box != kAudioObjectUnknown { AudioDeviceStop(box, proc); if let proc { AudioDeviceDestroyIOProcID(box, proc) }; AudioHardwareDestroyAggregateDevice(box); box = AudioObjectID(kAudioObjectUnknown); proc = nil }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = AudioObjectID(kAudioObjectUnknown) }
    }
    /// Leaves out Hark's own start and stop sounds.
    private static func ourselves() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid = ProcessInfo.processInfo.processIdentifier, id = AudioObjectID(kAudioObjectUnknown), n = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<pid_t>.size), &pid, &n, &id) == noErr && id != kAudioObjectUnknown ? [id] : []
    }
}

/// Turns one stream of sound into lines of text.
final class Liner: @unchecked Sendable {
    private let r: Recogniser, target: AVAudioFormat, done: @Sendable (Double, String) -> Void
    private let q = DispatchQueue(label: "hark.liner", qos: .userInitiated)
    private var change: Resampler?, from: AVAudioFormat?, cutter = LineCutter(), take: Take?, began = 0.0, clock = 0.0
    private var early: [AVAudioPCMBuffer] = []   // the last moment before speech, so first words are whole
    private let waiting = DispatchGroup()
    init?(_ r: Recogniser, _ done: @escaping @Sendable (Double, String) -> Void) { guard let f = r.format else { return nil }; self.r = r; target = f; self.done = done }

    func hear(_ b: AVAudioPCMBuffer) { q.async { [self] in
        if from != b.format { change = Resampler(from: b.format, to: target); from = b.format }
        guard let o = change?.convert(b) else { return }
        let secs = Double(o.frameLength) / target.sampleRate; clock += secs
        switch cutter.hear(Self.level(o), secs) {
        case .wait: early.append(o); while early.count > 25 { early.removeFirst() }
        case .begin:
            take = r.take(live: false); take?.begin { _ in }; began = clock
            for e in early { take?.feed(e) }; early = []; take?.feed(o)
            r.warm(live: false)
        case .go: take?.feed(o)
        case .cut: take?.feed(o); end()
        }
    } }
    private func end() {
        guard let t = take else { return }
        take = nil; let at = began; waiting.enter()
        Task { let s = (try? await t.finish()) ?? ""; done(at, s); waiting.leave() }
    }
    func finish() async { await withCheckedContinuation { c in q.async { [self] in end(); waiting.notify(queue: q) { c.resume() } } } }
    private static func level(_ b: AVAudioPCMBuffer) -> Float {
        let n = Int(b.frameLength); guard n > 0 else { return 0 }; var s: Float = 0
        if let p = b.int16ChannelData?[0] { for i in 0..<n { let v = Float(p[i]) / 32768; s += v * v } } else if let p = b.floatChannelData?[0] { for i in 0..<n { s += p[i] * p[i] } }
        return (s / Float(n)).squareRoot()
    }
}

@MainActor @Observable
final class MeetingRecorder {
    var now: Meeting?
    var list: [Meeting] = []
    var problem: String?
    var summing: String?   // the meeting being summarised
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let tidy: (String) -> String
    @ObservationIgnored private let micUID: () -> String?
    @ObservationIgnored private let r = Recogniser()
    @ObservationIgnored private let mic = Mic()
    @ObservationIgnored private let sound = ComputerSound()
    @ObservationIgnored private var mine: Liner?
    @ObservationIgnored private var theirs: Liner?
    @ObservationIgnored private var saver: Task<Void, Never>?
    init(store: Store, micUID: @escaping () -> String?, tidy: @escaping (String) -> String) { self.store = store; self.micUID = micUID; self.tidy = tidy; refresh() }
    func refresh() { list = (try? store.meetings()) ?? [] }

    func start() async {
        guard now == nil else { return }
        problem = nil
        do { if r.format == nil { try await r.load(live: false) } } catch { problem = error.localizedDescription; return }
        guard now == nil else { return }
        let m = Meeting(title: "Meeting, \(Date().formatted(date: .abbreviated, time: .shortened))"); now = m; try? store.save(m)
        mine = Liner(r) { at, s in DispatchQueue.main.async { MainActor.assumeIsolated { self.add(true, at, s) } } }
        theirs = Liner(r) { at, s in DispatchQueue.main.async { MainActor.assumeIsolated { self.add(false, at, s) } } }
        guard let mine, let theirs, let wide = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1) else { return }
        do { try sound.start { theirs.hear($0) } } catch { problem = "\(error.localizedDescription). Only your own voice is being written down." }
        mic.deviceUID = micUID()
        mic.onLost = { why in DispatchQueue.main.async { MainActor.assumeIsolated { self.problem = why } } }
        mic.start(format: wide, level: { _ in }, sink: { mine.hear($0) }, failed: { e in DispatchQueue.main.async { MainActor.assumeIsolated { self.problem = e.localizedDescription } } })
        // Saved every few seconds, so a crash or a flat battery loses almost nothing.
        saver = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); keep() } }
    }
    private func keep() { guard var m = now else { return }; m.seconds = Date().timeIntervalSince(m.began); now = m; try? store.save(m) }
    private func add(_ me: Bool, _ at: Double, _ raw: String) {
        let s = tidy(raw); guard !s.isEmpty, var m = now else { return }
        if me, Meeting.isEcho(s, of: m.lines.filter { !$0.me && abs($0.at - at) < 60 }.map(\.text)) { return }
        // Their words can arrive just after the echo of them.
        if !me { m.lines.removeAll { $0.me && abs($0.at - at) < 20 && Meeting.isEcho($0.text, of: [s]) } }
        let i = m.lines.lastIndex { $0.at <= at }.map { $0 + 1 } ?? 0
        m.lines.insert(.init(me: me, at: at, text: s), at: i); now = m
    }
    func stop() async {
        guard now != nil, let mine, let theirs else { return }
        self.mine = nil; self.theirs = nil; saver?.cancel(); sound.stop()
        await withCheckedContinuation { c in mic.stop(waitForLastWord: false) { _, _, _ in c.resume() } }
        await mine.finish(); await theirs.finish()
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }   // lets the last lines land
        keep(); let m = now; now = nil
        if let m, m.lines.isEmpty { try? store.deleteMeeting(m.id); problem = problem ?? "Nothing was said, so nothing was kept" }
        refresh()
        if let m, !m.lines.isEmpty, Writer.problem == nil { await summarise(m) }
    }
    func summarise(_ m: Meeting) async {
        if let p = Writer.problem { problem = p; return }
        summing = m.id; defer { summing = nil }
        do { let s = try await Writer.minutes(m.transcript); if var x = (try? store.meetings())?.first(where: { $0.id == m.id }) { x.summary = s; try store.save(x) }; refresh() } catch { problem = "The summary did not work. The full text is safe." }
    }
    func save(_ m: Meeting) { try? store.save(m); refresh() }
    func delete(_ m: Meeting) { try? store.deleteMeeting(m.id); refresh() }
}
