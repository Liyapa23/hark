import Foundation

/// The app's side: when the microphone is open, what is being listened to, and where the text goes.
/// Pure rules with no sound or screen code, so every awkward case can be tested.
struct Session {
    enum Source: String, Equatable { case keyboard, app, note, shortcut }
    struct Job: Equatable {
        var id: UUID, source: Source, began: Date
        var board: UUID?, field: String?
        var away: Date?
        /// The keyboard's last heartbeat. Nil until it is on screen, so opening Hark first does not count as leaving.
        var seen: Date?
        var heard = false, lastSound: Date
        var toHistoryOnly = false
        /// Set once listening is over and the words are being written.
        var closed: Date?
    }
    enum Event {
        case start(UUID, Source, board: UUID?, field: String?)
        case finish(UUID?), cancel(UUID?)
        case hidden(UUID, board: UUID?, field: String?), back(UUID, board: UUID?, field: String?)
        case here(UUID, board: UUID, at: Date)
        case sound, tick
        case text(UUID, String), failed(UUID, String)
        case collected
        case interrupted, resumed, micLost(String)
        case keepOpen, stop
        case keepFor(TimeInterval?)
    }
    enum Do: Equatable {
        case openMic, closeMic
        case begin(UUID), end(UUID), drop(UUID)
        case handOver(UUID, String), withdraw
        case save(Source, String), copy(String), note(String), say(String)
    }

    static let longest: TimeInterval = 20 * 60, comesBackWithin: TimeInterval = 3, worksWithin: TimeInterval = 25
    static let nothingHeard: TimeInterval = 45, longPause: TimeInterval = 150, collectsWithin: TimeInterval = 8
    /// This long without a heartbeat and the keyboard has gone.
    static let quietFor: TimeInterval = 1.5

    private(set) var job: Job?
    private(set) var micOpen = false
    /// Stays ready between dictations. Otherwise the microphone closes after each one.
    private(set) var staysOpen = false
    private(set) var ends: Date?
    private(set) var last: Status.Ending?
    /// Nil means "until I stop".
    private(set) var keepFor: TimeInterval? = 15 * 60
    private var waitingFor: (id: UUID, until: Date)?

    init(keepFor: TimeInterval? = 15 * 60) { self.keepFor = keepFor }

    var phase: Status.Phase { if let job { job.closed == nil ? .listening : .working } else { micOpen ? .waiting : .off } }

    mutating func handle(_ e: Event, now: Date) -> [Do] {
        switch e {
        case .start(let id, let source, let board, let field):
            // The same request can arrive twice, once by a tap on the shoulder and once by the link that opened the app.
            if job?.id == id || last?.id == id { return [] }
            guard job == nil else { last = .init(id: id, note: "Hark is already listening"); return [] }
            var out: [Do] = waitingFor == nil ? [] : [.withdraw]
            waitingFor = nil
            if source == .keyboard { staysOpen = true }
            job = Job(id: id, source: source, began: now, board: board, field: field, lastSound: now)
            if !micOpen { micOpen = true; out.append(.openMic) }
            return out + [.begin(id)]

        case .finish(let id):
            guard id == nil || id == job?.id else { return [] }
            return close(now)
        case .cancel(let id):
            guard let j = job, id == nil || id == j.id else { return [] }
            return [.drop(j.id)] + over(nil, now)

        case .hidden(let id, let board, let field):
            if let w = waitingFor, w.id == id { waitingFor?.until = min(w.until, now + Self.comesBackWithin); return [] }
            // A new keyboard can appear before the old one says goodbye. Only the one in use counts.
            guard job?.id == id, job?.board == board else { return [] }
            job?.away = now; if field != nil { job?.field = field }
            return []
        case .back(let id, let board, let field):
            guard let j = job, j.id == id else { return [] }
            if let a = j.away ?? j.seen, now.timeIntervalSince(a) > Self.comesBackWithin || j.field != field { return [] }
            job?.away = nil; job?.seen = now; job?.board = board; job?.field = field
            return []

        case .here(let id, let board, let at):
            guard let j = job, j.id == id, j.board == board, at > j.seen ?? .distantPast else { return [] }
            if let a = j.away { guard at > a, at.timeIntervalSince(a) <= Self.comesBackWithin else { return [] } }
            job?.seen = at; job?.away = nil; return []

        case .sound: job?.heard = true; job?.lastSound = now; return []
        case .tick: return clock(now)

        case .text(let id, let text):
            guard let j = job, j.id == id else { return [] }
            guard !text.isEmpty else { return failed(j, "Nothing heard", now) }
            var out: [Do] = [.save(j.source, text)]
            let gone = j.away.map { now.timeIntervalSince($0) > Self.comesBackWithin } ?? false
            switch j.source {
            case .keyboard:
                if j.toHistoryOnly || gone { out.append(.say("Saved in History")) }
                else { out.append(.handOver(id, text)); waitingFor = (id, j.away.map { $0 + Self.comesBackWithin } ?? now + Self.collectsWithin) }
            case .note: out.append(.note(text))
            case .app, .shortcut: out.append(.copy(text))
            }
            return out + over(nil, now)
        case .failed(let id, let why):
            guard let j = job, j.id == id else { return [] }
            return failed(j, why, now)
        case .collected: waitingFor = nil; return []

        case .interrupted:
            guard micOpen else { return [] }
            micOpen = false
            return close(now)
        case .resumed:
            guard !micOpen, staysOpen else { return [] }
            micOpen = true; return [.openMic]
        case .micLost(let why):
            micOpen = false; staysOpen = false; ends = nil
            guard let j = job else { return [.closeMic, .say(why)] }
            // If something was said before the microphone went, keep it.
            if j.closed == nil, j.heard { return close(now) + [.closeMic, .say(why)] }
            return [.drop(j.id), .closeMic] + over(why, now) + [.say(why)]

        case .keepOpen:
            staysOpen = true; renew(now)
            guard !micOpen else { return [] }
            micOpen = true; return [.openMic]
        case .stop:
            staysOpen = false; ends = nil
            let out = close(now)
            guard job == nil, micOpen else { return out }
            micOpen = false; return out + [.closeMic]
        case .keepFor(let t):
            keepFor = t; if staysOpen, job == nil { renew(now) }
            return []
        }
    }

    /// Stop listening and write what was said.
    private mutating func close(_ now: Date) -> [Do] {
        guard let j = job, j.closed == nil else { return [] }
        job?.closed = now; return [.end(j.id)]
    }
    private mutating func failed(_ j: Job, _ why: String, _ now: Date) -> [Do] {
        [.drop(j.id)] + over(why, now) + (j.source == .keyboard ? [] : [.say(why)])
    }
    private mutating func over(_ note: String?, _ now: Date) -> [Do] {
        guard let j = job else { return [] }
        last = .init(id: j.id, note: note); job = nil
        if staysOpen { renew(now); return [] }
        guard micOpen else { return [] }
        micOpen = false; return [.closeMic]
    }
    private mutating func renew(_ now: Date) { ends = keepFor.map { now + $0 } }

    private mutating func clock(_ now: Date) -> [Do] {
        var out: [Do] = []
        if let w = waitingFor, now > w.until { waitingFor = nil; out.append(.withdraw) }
        if let j = job, j.away == nil, let s = j.seen, now.timeIntervalSince(s) > Self.quietFor { job?.away = s }
        if let j = job {
            if let c = j.closed {
                if now.timeIntervalSince(c) > Self.worksWithin { out += failed(j, "That took too long", now) }
            } else if let a = j.away, now.timeIntervalSince(a) > Self.comesBackWithin {
                job?.toHistoryOnly = true; out += close(now)
            } else if now.timeIntervalSince(j.began) >= Self.longest {
                out += close(now) + [.say("20 minutes is the most in one go")]
            } else if !j.heard, now.timeIntervalSince(j.began) > Self.nothingHeard {
                out += failed(j, "Nothing heard", now)
            } else if now.timeIntervalSince(j.lastSound) > Self.longPause {
                out += close(now)
            }
        } else if staysOpen, let e = ends, now >= e {
            staysOpen = false; ends = nil
            if micOpen { micOpen = false; out.append(.closeMic) }
        }
        return out
    }

    func status(now: Date, level: Double, words: String) -> Status {
        let k = job?.source == .keyboard
        // Words are shared only with the keyboard that asked for them.
        return Status(phase: phase, id: job?.id, beat: now, began: job?.began, ends: ends, level: level, words: k ? words : "",
                      forKeyboard: k, away: job?.away, seen: job?.seen, field: job?.field, last: last)
    }
}
