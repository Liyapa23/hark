import XCTest

final class SessionTests: XCTestCase {
    let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000), id = UUID(), board = UUID()
    func listening(_ s: Session.Source = .keyboard, keep: TimeInterval? = 900) -> Session {
        var x = Session(keepFor: keep)
        XCTAssertEqual(x.handle(.start(id, s, board: board, field: "a"), now: t0), [.openMic, .begin(id)])
        _ = x.handle(.sound, now: t0); return x
    }
    func testKeyboardJourneyStaysReadyThenCloses() {
        var s = listening()
        XCTAssertEqual(s.handle(.finish(id), now: t0 + 5), [.end(id)]); XCTAssertEqual(s.phase, .working)
        XCTAssertEqual(s.handle(.text(id, "Hi"), now: t0 + 6), [.save(.keyboard, "Hi"), .handOver(id, "Hi")]); XCTAssertEqual(s.phase, .waiting)
        XCTAssertEqual(s.handle(.tick, now: t0 + 7), []); XCTAssertEqual(s.handle(.tick, now: t0 + 15), [.withdraw], "text nobody collected is removed")
        XCTAssertEqual(s.handle(.tick, now: t0 + 905), []); XCTAssertEqual(s.handle(.tick, now: t0 + 907), [.closeMic]); XCTAssertEqual(s.phase, .off)
    }
    func testOtherSourcesCloseTheMicrophoneAtOnce() {
        for (src, act) in [(Session.Source.app, Session.Do.copy("Hi")), (.shortcut, .copy("Hi")), (.note, .note("Hi"))] {
            var s = listening(src); _ = s.handle(.finish(nil), now: t0 + 1)
            XCTAssertEqual(s.handle(.text(id, "Hi"), now: t0 + 2), [.save(src, "Hi"), act, .closeMic]); XCTAssertEqual(s.phase, .off)
        }
    }
    func testUntilIStop() {
        var s = listening(keep: nil); _ = s.handle(.finish(id), now: t0); _ = s.handle(.text(id, "Hi"), now: t0); _ = s.handle(.tick, now: t0 + 20)
        XCTAssertEqual(s.handle(.tick, now: t0 + 999_999), []); XCTAssertEqual(s.handle(.stop, now: t0 + 999_999), [.closeMic])
    }
    func testSameRequestTwiceAndSecondRequest() {
        var s = listening(); XCTAssertEqual(s.handle(.start(id, .keyboard, board: board, field: "a"), now: t0), [])
        let two = UUID(); XCTAssertEqual(s.handle(.start(two, .keyboard, board: board, field: "a"), now: t0), [])
        XCTAssertEqual(s.last, .init(id: two, note: "Hark is already listening")); XCTAssertEqual(s.job?.id, id)
    }
    func testHiddenKeyboardFinishesIntoHistoryAfterThreeSeconds() {
        var s = listening(); _ = s.handle(.hidden(id, board: board, field: "a"), now: t0 + 1)
        XCTAssertEqual(s.handle(.tick, now: t0 + 3.9), []); XCTAssertEqual(s.handle(.tick, now: t0 + 4.1), [.end(id)])
        XCTAssertEqual(s.handle(.text(id, "Hi"), now: t0 + 5), [.save(.keyboard, "Hi"), .say("Saved in History")])
    }
    /// iOS can end a keyboard before it says goodbye. Then only its heartbeat stops.
    func testKeyboardThatVanishesWithoutAWordFinishesIntoHistory() {
        var s = listening(); _ = s.handle(.here(id, board: board, at: t0 + 2), now: t0 + 2)
        XCTAssertEqual(s.handle(.tick, now: t0 + 3), []); XCTAssertNil(s.job?.away)
        XCTAssertEqual(s.handle(.tick, now: t0 + 3.6), []); XCTAssertEqual(s.job?.away, t0 + 2)
        XCTAssertEqual(s.handle(.tick, now: t0 + 5.1), [.end(id)])
        XCTAssertEqual(s.handle(.text(id, "Hi"), now: t0 + 6), [.save(.keyboard, "Hi"), .say("Saved in History")])
    }
    func testHeartbeats() {
        var s = listening(); XCTAssertEqual(s.handle(.tick, now: t0 + 40), [], "none yet: the owner is still on the way back from Hark"); XCTAssertNil(s.job?.away)
        _ = s.handle(.here(id, board: board, at: t0 + 41), now: t0 + 41); _ = s.handle(.tick, now: t0 + 43); XCTAssertNotNil(s.job?.away)
        _ = s.handle(.here(id, board: UUID(), at: t0 + 43), now: t0 + 43); XCTAssertNotNil(s.job?.away, "another keyboard does not count")
        _ = s.handle(.here(id, board: board, at: t0 + 43.5), now: t0 + 43.5); XCTAssertNil(s.job?.away, "it was only slow")
        _ = s.handle(.back(id, board: UUID(), field: "b"), now: t0 + 44); XCTAssertEqual(s.job?.field, "a", "a new keyboard in another box does not take over")
    }
    func testBackInTimeOnlyInTheSameBox() {
        var s = listening(); _ = s.handle(.hidden(id, board: board, field: "a"), now: t0 + 1); _ = s.handle(.back(id, board: UUID(), field: "a"), now: t0 + 3); XCTAssertNil(s.job?.away)
        var x = listening(); _ = x.handle(.hidden(id, board: board, field: "a"), now: t0 + 1); _ = x.handle(.back(id, board: board, field: "b"), now: t0 + 2); XCTAssertNotNil(x.job?.away)
    }
    func testGoodbyeFromAnOldKeyboardIsIgnored() {
        var s = listening(); _ = s.handle(.back(id, board: UUID(), field: "a"), now: t0 + 1); _ = s.handle(.hidden(id, board: board, field: "a"), now: t0 + 1.1); XCTAssertNil(s.job?.away)
    }
    func testHiddenAfterHandingOverShortensTheWait() {
        var s = listening(); _ = s.handle(.finish(id), now: t0); _ = s.handle(.text(id, "Hi"), now: t0 + 1); _ = s.handle(.hidden(id, board: board, field: "a"), now: t0 + 1)
        XCTAssertEqual(s.handle(.tick, now: t0 + 4.1), [.withdraw])
    }
    func testTwentyMinutes() {
        var s = listening(); for i in 1..<20 { _ = s.handle(.sound, now: t0 + Double(i) * 60) }
        XCTAssertEqual(s.handle(.tick, now: t0 + 1199), []); XCTAssertEqual(s.handle(.tick, now: t0 + 1200).first, .end(id))
    }
    func testSilence() {
        var s = Session(); _ = s.handle(.start(id, .keyboard, board: board, field: "a"), now: t0)
        XCTAssertEqual(s.handle(.tick, now: t0 + 44), []); XCTAssertEqual(s.handle(.tick, now: t0 + 46), [.drop(id)]); XCTAssertEqual(s.last?.note, "Nothing heard"); XCTAssertEqual(s.phase, .waiting)
        var p = listening(); XCTAssertEqual(p.handle(.tick, now: t0 + 151), [.end(id)], "a long pause keeps what was said")
        var e = listening(); _ = e.handle(.finish(id), now: t0); XCTAssertEqual(e.handle(.text(id, ""), now: t0), [.drop(id)])
    }
    func testPhoneCall() {
        var s = listening(); XCTAssertEqual(s.handle(.interrupted, now: t0 + 2), [.end(id)]); _ = s.handle(.text(id, "Hi"), now: t0 + 3); XCTAssertEqual(s.phase, .off)
        XCTAssertEqual(s.handle(.resumed, now: t0 + 60), [.openMic]); XCTAssertEqual(s.phase, .waiting)
        var x = listening(); _ = x.handle(.interrupted, now: t0); _ = x.handle(.text(id, "Hi"), now: t0); _ = x.handle(.tick, now: t0 + 901)
        XCTAssertEqual(x.handle(.resumed, now: t0 + 902), [], "the time ran out during the call")
    }
    func testMicrophoneLost() {
        var s = Session(); _ = s.handle(.start(id, .keyboard, board: board, field: "a"), now: t0)
        XCTAssertEqual(s.handle(.micLost("No"), now: t0), [.drop(id), .closeMic, .say("No")]); XCTAssertEqual(s.phase, .off); XCTAssertEqual(s.last?.note, "No")
        var h = listening(); XCTAssertEqual(h.handle(.micLost("No"), now: t0 + 1), [.end(id), .closeMic, .say("No")])
    }
    func testWritingThatNeverEnds() { var s = listening(); _ = s.handle(.finish(id), now: t0); XCTAssertEqual(s.handle(.tick, now: t0 + 26), [.drop(id)]); XCTAssertEqual(s.phase, .waiting) }
    func testCancelAndStop() {
        var s = listening(); XCTAssertEqual(s.handle(.cancel(UUID()), now: t0), []); XCTAssertEqual(s.handle(.cancel(id), now: t0), [.drop(id)]); XCTAssertEqual(s.phase, .waiting)
        var x = listening(); XCTAssertEqual(x.handle(.stop, now: t0), [.end(id)]); XCTAssertEqual(x.handle(.text(id, "Hi"), now: t0).last, .closeMic)
    }
    func testWordsAreOnlySharedWithTheKeyboard() {
        XCTAssertEqual(listening(.note).status(now: t0, level: 0, words: "private").words, ""); XCTAssertEqual(listening().status(now: t0, level: 0, words: "hello").words, "hello")
    }
}
