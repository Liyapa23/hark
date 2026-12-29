import XCTest

final class KeyboardTalkTests: XCTestCase {
    let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000), id = UUID()
    func alive(_ p: Status.Phase, _ i: UUID? = nil, at: TimeInterval = 0, away: TimeInterval? = nil, field: String? = nil, last: Status.Ending? = nil) -> Status {
        Status(phase: p, id: i, beat: t0 + at, forKeyboard: i != nil, away: away.map { t0 + $0 }, field: field, last: last)
    }
    func ready(_ s: Status?) -> KeyboardTalk { var k = KeyboardTalk(); _ = k.handle(.status(s), now: t0); _ = k.handle(.shown(field: "a", access: true), now: t0); return k }
    /// A keyboard already listening, with the app awake.
    func listening() -> KeyboardTalk { var k = ready(alive(.waiting)); _ = k.handle(.talk(id, field: "a"), now: t0); _ = k.handle(.status(alive(.listening, id)), now: t0); return k }

    func testNoFullAccessIsLockedAndTalkDoesNothing() {
        var k = KeyboardTalk(); _ = k.handle(.shown(field: "a", access: false), now: t0)
        XCTAssertEqual(k.state, .locked); XCTAssertEqual(k.handle(.talk(id, field: "a"), now: t0), [])
        _ = k.handle(.shown(field: "a", access: true), now: t0); XCTAssertEqual(k.state, .ready)
    }
    func testWholeJourneyWithTheAppAwake() {
        var k = ready(alive(.waiting))
        XCTAssertEqual(k.handle(.talk(id, field: "a"), now: t0), [.send(.start, id, field: "a")])
        _ = k.handle(.status(alive(.listening, id)), now: t0 + 0.2); XCTAssertEqual(k.state, .listening(id))
        XCTAssertEqual(k.handle(.finish, now: t0 + 1), [.send(.finish, id, field: nil)]); XCTAssertEqual(k.state, .working(id, t0 + 1))
        let a = Answer(id: id, text: "Hello", at: t0)
        XCTAssertEqual(k.handle(.answer(a), now: t0 + 1.4), [.insert("Hello")]); XCTAssertEqual(k.state, .ready)
        XCTAssertEqual(k.handle(.answer(a), now: t0 + 1.5), [], "never twice")
    }
    func testAnAppThatIsAsleepIsOpened() {
        for s in [nil, alive(.off), alive(.waiting, at: -10)] {
            var k = ready(s); XCTAssertEqual(k.handle(.talk(id, field: "a"), now: t0), [.send(.start, id, field: "a"), .openApp(id)])
        }
    }
    func testComingBackAfterTheAppOpenedJoinsTheDictation() {
        var k = ready(nil); _ = k.handle(.talk(id, field: "a"), now: t0)
        _ = k.handle(.status(alive(.listening, id, at: 1)), now: t0 + 1)
        XCTAssertEqual(k.handle(.hidden(field: "a"), now: t0 + 1.1), [], "leaving for the app is not putting the keyboard away")
        let later = alive(.listening, id, at: 9)
        // iOS often makes a new keyboard on return.
        var n = KeyboardTalk(); _ = n.handle(.status(later), now: t0 + 9)
        XCTAssertEqual(n.handle(.shown(field: "z", access: true), now: t0 + 9), [.send(.back, id, field: "z")]); XCTAssertEqual(n.state, .listening(id))
        // Or keeps the old one.
        _ = k.handle(.status(later), now: t0 + 9)
        XCTAssertEqual(k.handle(.shown(field: "a", access: true), now: t0 + 9), [.send(.back, id, field: "a")])
    }
    func testHiddenThenBackInTime() {
        var k = listening()
        XCTAssertEqual(k.handle(.hidden(field: "a"), now: t0 + 2), [.send(.hidden, id, field: "a")])
        _ = k.handle(.status(alive(.listening, id, at: 4, away: 2, field: "a")), now: t0 + 4)
        XCTAssertEqual(k.handle(.shown(field: "a", access: true), now: t0 + 4.5), [.send(.back, id, field: "a")]); XCTAssertEqual(k.state, .listening(id))
    }
    func testBackTooLateOrInAnotherBoxDoesNotInsert() {
        for (field, at) in [("a", 5.5), ("b", 3.0)] {
            var k = listening(); _ = k.handle(.hidden(field: "a"), now: t0 + 2)
            _ = k.handle(.status(alive(.listening, id, at: at, away: 2, field: "a")), now: t0 + at)
            XCTAssertEqual(k.handle(.shown(field: field, access: true), now: t0 + at), []); XCTAssertEqual(k.state, .ready)
            XCTAssertEqual(k.handle(.answer(Answer(id: id, text: "Private", at: t0)), now: t0 + at), [])
        }
    }
    func testHeartbeatOnlyWhileOnScreen() {
        var k = listening(); XCTAssertEqual(k.hereFor, id); _ = k.handle(.hidden(field: "a"), now: t0 + 1); XCTAssertNil(k.hereFor)
        var o = ready(nil); _ = o.handle(.talk(id, field: "a"), now: t0); _ = o.handle(.status(alive(.listening, id)), now: t0 + 1)
        XCTAssertEqual(o.state, .listening(id)); XCTAssertNil(o.hereFor, "Hark is opening, so this keyboard is about to go")
        _ = o.handle(.shown(field: "a", access: true), now: t0 + 2); XCTAssertEqual(o.hereFor, id)
    }
    func testANewKeyboardChecksTheBoxEvenBeforeTheAppNoticedTheOldOneWent() {
        for (field, state) in [("a", KeyboardTalk.State.listening(id)), ("b", .ready)] {
            var s = alive(.listening, id, at: 1, field: "a"); s.seen = t0 + 0.5
            var n = KeyboardTalk(); _ = n.handle(.status(s), now: t0 + 1); _ = n.handle(.shown(field: field, access: true), now: t0 + 1); XCTAssertEqual(n.state, state)
        }
    }
    func testANewKeyboardAlsoChecksTheBox() {
        var n = KeyboardTalk(); _ = n.handle(.status(alive(.listening, id, at: 1, away: 0.5, field: "a")), now: t0 + 1)
        XCTAssertEqual(n.handle(.shown(field: "b", access: true), now: t0 + 1), []); XCTAssertEqual(n.state, .ready)
    }
    func testNothingHangs() {
        var k = ready(alive(.waiting)); _ = k.handle(.talk(id, field: "a"), now: t0)
        XCTAssertEqual(k.handle(.tick, now: t0 + 1), []); XCTAssertEqual(k.state, .asking(id, t0))
        XCTAssertEqual(k.handle(.tick, now: t0 + 1.6), [.send(.cancel, id, field: nil)]); guard case .problem = k.state else { return XCTFail() }
        let again = UUID(); XCTAssertEqual(k.handle(.talk(again, field: "a"), now: t0 + 2), [.send(.start, again, field: "a"), .openApp(again)], "the next tap opens the app")
        _ = k.handle(.tick, now: t0 + 8); guard case .problem = k.state else { return XCTFail() }
        _ = k.handle(.tick, now: t0 + 15); XCTAssertEqual(k.state, .ready)
    }
    func testAppClosedWhileListeningOrWriting() {
        var k = listening(); _ = k.handle(.tick, now: t0 + 4); XCTAssertEqual(k.state, .listening(id))
        _ = k.handle(.tick, now: t0 + 6); guard case .problem = k.state else { return XCTFail() }
        var w = listening(); _ = w.handle(.finish, now: t0); _ = w.handle(.tick, now: t0 + 6); guard case .problem = w.state else { return XCTFail() }
    }
    func testAppFinishesByItselfAndReasonsAreShown() {
        var k = listening(); _ = k.handle(.status(alive(.working, id, at: 1)), now: t0 + 1); XCTAssertEqual(k.state, .working(id, t0 + 1))
        _ = k.handle(.status(alive(.waiting, at: 2, last: .init(id: id, note: "Nothing heard"))), now: t0 + 2); XCTAssertEqual(k.state, .problem("Nothing heard", t0 + 2))
    }
    func testEndingWithoutTextGivesUpQuietly() {
        var k = listening(); _ = k.handle(.finish, now: t0)
        let s = alive(.waiting, at: 1, last: .init(id: id, note: nil))
        _ = k.handle(.status(s), now: t0 + 1); XCTAssertNotEqual(k.state, .ready); _ = k.handle(.status(s), now: t0 + 2.2); XCTAssertEqual(k.state, .ready)
    }
    func testCancel() {
        var k = listening(); XCTAssertEqual(k.handle(.cancel, now: t0), [.send(.cancel, id, field: nil)]); XCTAssertEqual(k.state, .ready)
        _ = k.handle(.status(alive(.listening, id)), now: t0); XCTAssertEqual(k.state, .ready)
    }
}
