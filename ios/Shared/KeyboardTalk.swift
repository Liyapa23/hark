import Foundation

/// What the talk button on the keyboard is doing. Pure rules: events in, things to do out.
struct KeyboardTalk {
    enum State: Equatable {
        case locked                      // Full Access is off
        case ready
        case opening(UUID, Date)         // the app is being opened
        case asking(UUID, Date)          // the app is open and has been asked
        case listening(UUID)
        case working(UUID, Date)
        case problem(String, Date)
        var id: UUID? {
            switch self { case .opening(let i, _), .asking(let i, _), .listening(let i), .working(let i, _): i; default: nil }
        }
    }
    enum Event {
        case shown(field: String?, access: Bool)
        case hidden(field: String?)
        case talk(UUID, field: String?), finish, cancel
        case status(Status?), answer(Answer), tick
    }
    enum Do: Equatable { case send(Ask.Kind, UUID, field: String?), openApp(UUID), insert(String) }

    static let answersWithin: TimeInterval = 1.5, opensWithin: TimeInterval = 5, worksWithin: TimeInterval = 30
    static let comesBackWithin: TimeInterval = 3, problemShows: TimeInterval = 6

    private(set) var state = State.ready
    private(set) var status: Status?
    /// The app did not answer although it looked alive, so the next tap opens it.
    private var deaf = false
    /// The keyboard is about to vanish because the app is opening. That is not "the owner put it away".
    private var travelling = false
    /// The dictation this keyboard is on screen for, if any. It sends a heartbeat for it.
    var hereFor: UUID? {
        guard !travelling, hiddenAt == nil else { return nil }
        switch state { case .listening(let i), .working(let i, _): return i; default: return nil }
    }
    private var hiddenAt: Date?, hiddenField: String?
    private var ended: UUID?, endedAt: Date?

    mutating func handle(_ e: Event, now: Date) -> [Do] {
        switch e {
        case .shown(let field, let access):
            guard access else { state = .locked; return [] }
            if state == .locked { state = .ready }
            return come(back: field, now)
        case .hidden(let field):
            guard !travelling else { return [] }
            guard let id = state.id else { return [] }
            hiddenAt = now; hiddenField = field
            return [.send(.hidden, id, field: field)]
        case .talk(let id, let field):
            switch state { case .ready, .problem: break; default: return [] }
            ended = nil; endedAt = nil
            if !deaf, let s = status, s.isAlive(now) {
                if s.phase == .waiting { state = .asking(id, now); return [.send(.start, id, field: field)] }
                if s.phase == .listening, let other = s.id { state = .listening(other); return [] }
                if s.phase == .working { state = .problem("Still writing the last one. Try again in a moment", now); return [] }
            }
            deaf = false; travelling = true; state = .opening(id, now)
            return [.send(.start, id, field: field), .openApp(id)]
        case .finish:
            guard case .listening(let id) = state else { return [] }
            state = .working(id, now); return [.send(.finish, id, field: nil)]
        case .cancel:
            guard let id = state.id else { return [] }
            state = .ready; ended = id; travelling = false; return [.send(.cancel, id, field: nil)]
        case .status(let s):
            status = s; return follow(now)
        case .answer(let a):
            guard a.id == state.id else { return [] }
            state = .ready; ended = a.id; hiddenAt = nil
            return [.insert(a.text)]
        case .tick:
            return clock(now)
        }
    }

    /// The keyboard has appeared, perhaps as a new copy that remembers nothing. The app's own record says what is going on.
    private mutating func come(back field: String?, _ now: Date) -> [Do] {
        travelling = false
        defer { hiddenAt = nil; hiddenField = nil }
        guard let s = status, s.isAlive(now), s.forKeyboard, let id = s.id, s.phase == .listening || s.phase == .working, id != ended else {
            switch state {
            case .listening, .working: state = .ready
            case .opening(_, let since) where now.timeIntervalSince(since) > Self.opensWithin: state = .ready
            default: break
            }
            return []
        }
        if let left = hiddenAt ?? s.away ?? s.seen {
            let same = (hiddenAt != nil ? hiddenField : s.field) == field
            guard same, now.timeIntervalSince(left) <= Self.comesBackWithin else { state = .ready; ended = id; return [] }
        }
        state = s.phase == .listening ? .listening(id) : .working(id, now)
        return [.send(.back, id, field: field)]
    }

    private mutating func follow(_ now: Date) -> [Do] {
        guard let s = status, let id = state.id else { return [] }
        if let l = s.last, l.id == id {
            if let n = l.note { travelling = false; state = .problem(n, now); ended = id; return [] }
            // It ended with nothing to say. Give the text a moment to turn up, then stop waiting.
            if endedAt == nil { endedAt = now }
            if now.timeIntervalSince(endedAt!) > 1 { state = .ready; ended = id; endedAt = nil }
            return []
        }
        guard s.isAlive(now), s.id == id else { return [] }
        switch (s.phase, state) {
        case (.listening, .asking), (.listening, .opening): state = .listening(id)
        case (.working, .asking), (.working, .opening), (.working, .listening): state = .working(id, now)
        default: break
        }
        return []
    }

    private mutating func clock(_ now: Date) -> [Do] {
        _ = follow(now)
        switch state {
        case .asking(let id, let since) where now.timeIntervalSince(since) > Self.answersWithin:
            deaf = true; ended = id; state = .problem("Hark has closed. Tap Speak to open it", now)
            return [.send(.cancel, id, field: nil)]
        case .opening(let id, let since) where now.timeIntervalSince(since) > Self.opensWithin:
            travelling = false; ended = id; state = .problem("Open the Hark app, then come back here", now)
        case .listening(let id) where status?.isAlive(now) != true:
            deaf = true; ended = id; state = .problem("Hark was closed. Open it to find your words", now)
        case .working(let id, let since) where now.timeIntervalSince(since) > Self.worksWithin || status?.isAlive(now) != true:
            ended = id; state = .problem("That took too long. Look in Hark, History", now)
        case .problem(_, let since) where now.timeIntervalSince(since) > Self.problemShows:
            state = .ready
        default: break
        }
        return []
    }
}
