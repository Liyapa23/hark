import XCTest

final class WireTests: XCTestCase {
    var folder: URL!, wire: Wire!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); wire = Wire(folder: folder, name: "test.\(UUID().uuidString)") }
    override func tearDown() { wire = nil; try? FileManager.default.removeItem(at: folder) }
    func testRequestsComeOutInOrderAndOnce() {
        let id = UUID(), t = Date()
        wire.send(Ask(id: id, kind: .finish, at: t + 2)); wire.send(Ask(id: id, kind: .start, at: t)); wire.send(Ask(id: id, kind: .hidden, at: t + 1, field: "a"))
        XCTAssertEqual(wire.takeAsks().map(\.kind), [.start, .hidden, .finish]); XCTAssertEqual(wire.takeAsks(), [])
    }
    /// The signal can wake the app just before the link that opens it. The link must still find the request.
    func testTheSignalLeavesAStartForTheLink() {
        let id = UUID(), t = Date()
        wire.send(Ask(id: id, kind: .start, at: t)); wire.send(Ask(id: id, kind: .finish, at: t + 1))
        XCTAssertEqual(wire.takeAsks(leavingStarts: true).map(\.kind), [.finish])
        XCTAssertEqual(wire.takeAsks().map(\.kind), [.start]); XCTAssertEqual(wire.takeAsks(), [])
    }
    func testTextIsHandedOverOnceToTheRightKeyboard() throws {
        let id = UUID(); wire.put(Answer(id: id, text: "Hello", at: .now))
        XCTAssertNil(wire.takeAnswer(UUID())); XCTAssertEqual(wire.takeAnswer(id)?.text, "Hello"); XCTAssertNil(wire.takeAnswer(id))
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: folder.path), ["asks"], "nothing is left behind")
    }
    func testStatusRoundTripAndHeartbeat() throws {
        let now = Date(); wire.put(Status(phase: .waiting, beat: now)); let s = try XCTUnwrap(wire.status())
        XCTAssertTrue(s.isAlive(now + 4)); XCTAssertFalse(s.isAlive(now + 6)); XCTAssertFalse(Status(phase: .off, beat: now).isAlive(now))
    }
    func testTap() { let e = expectation(description: "tap"); e.assertForOverFulfill = false; wire.watch(.ask) { e.fulfill() }; wire.tap(.ask); wait(for: [e], timeout: 3) }
}
