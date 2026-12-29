import HarkCore
import XCTest

final class TypingTests: XCTestCase {
    func testCapitals() {
        let cases: [(String?, Bool)] = [(nil, true), ("", true), ("Hello", false), ("Hello ", false), ("Hello. ", true), ("Hello.", false), ("Really? ", true), ("“Stop!” ", true), ("One\n", true), ("One\n  ", true), ("e.g. ", false), ("at 5.30 ", false), ("   ", true)]
        for (b, yes) in cases { XCTAssertEqual(Typing.wantsCapital(before: b, .sentences), yes, "\(b ?? "nil")") }
        XCTAssertTrue(Typing.wantsCapital(before: "new york ", .words)); XCTAssertFalse(Typing.wantsCapital(before: "", .none)); XCTAssertTrue(Typing.wantsCapital(before: "ab", .all))
    }
    func testDoubleSpace() {
        XCTAssertTrue(Typing.spaceMakesStop(before: "Hello ", sinceLastSpace: 0.3)); XCTAssertTrue(Typing.spaceMakesStop(before: "(yes) ", sinceLastSpace: 0.3))
        XCTAssertFalse(Typing.spaceMakesStop(before: "Hello ", sinceLastSpace: 2)); XCTAssertFalse(Typing.spaceMakesStop(before: "Hello. ", sinceLastSpace: 0.3))
        XCTAssertFalse(Typing.spaceMakesStop(before: " ", sinceLastSpace: 0.3)); XCTAssertFalse(Typing.spaceMakesStop(before: "Hello ", sinceLastSpace: nil))
    }
    func testHeldDelete() { XCTAssertEqual(Typing.deleteStep(before: "one two", repeats: 3), 1); XCTAssertEqual(Typing.deleteStep(before: "one two ", repeats: 20), 4); XCTAssertEqual(Typing.deleteStep(before: nil, repeats: 20), 1) }
    func testUndo() {
        XCTAssertEqual(Typing.undoCount(inserted: " hello", before: "Say hello"), 6); XCTAssertNil(Typing.undoCount(inserted: "hello", before: "hello!")); XCTAssertNil(Typing.undoCount(inserted: "hello", before: nil))
        XCTAssertEqual(Typing.undoCount(inserted: "A long one. The end.", before: "The end."), 20)
    }
    func testReturnLabels() { for (n, s) in [(0, "return"), (6, "Search"), (7, "Send"), (9, "Done"), (99, "return")] { XCTAssertEqual(Typing.returnLabel(n), s) } }
    func testEveryKeyFitsOnEveryWidth() {
        for w in [320, 375, 390, 393, 402, 420, 430, 440, 568, 750, 844, 956] as [CGFloat] {
            for h in [154, 222] as [CGFloat] { for p in [Page.letters, .numbers, .symbols] { for g in [true, false] {
                let k = KeyPlan(page: p, size: CGSize(width: w, height: h), globe: g), all = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: -0.01, dy: -0.01)
                XCTAssertEqual(Set(k.spots.map(\.key)).count, k.spots.count, "no key twice")
                for (i, a) in k.spots.enumerated() {
                    XCTAssertTrue(all.contains(a.cap), "\(a.key) at \(w)"); XCTAssertGreaterThan(a.cap.width, 24); XCTAssertGreaterThan(a.cap.height, 28)
                    for b in k.spots[(i + 1)...] { XCTAssertFalse(a.cap.insetBy(dx: 0.1, dy: 0.1).intersects(b.cap), "\(a.key) \(b.key)") }
                }
                // No dead gaps: every point belongs to a key.
                for x in stride(from: 1, to: w, by: 7) { for y in stride(from: 1, to: h, by: 11) { XCTAssertNotNil(k.key(at: CGPoint(x: x, y: y)), "\(x),\(y) at \(w)") } }
            } } }
        }
    }
    func testAllLettersArePresentInUKOrder() { XCTAssertEqual(KeyPlan.rows(.letters).map { $0.joined() }, ["qwertyuiop", "asdfghjkl", "zxcvbnm"]); XCTAssertTrue(KeyPlan.rows(.numbers)[1].contains("£")) }
    func testDictationFitsTheTextBeforeIt() { XCTAssertEqual(Cleaner.fit("Hello there.", after: "Hi."), " Hello there."); XCTAssertEqual(Cleaner.fit("The plan.", after: "Here is"), " the plan."); XCTAssertEqual(Cleaner.fit("Hello.", after: nil), "Hello.") }
}

final class PlanTests: XCTestCase {
    func testEveryPointHasOneKey() {
        for globe in [true, false] { for page in [Page.letters, .numbers, .symbols] {
            let p = KeyPlan(page: page, size: CGSize(width: 440, height: 222), globe: globe)
            XCTAssertTrue(p.spots.contains { $0.key == .emoji }); XCTAssertEqual(p.spots.contains { $0.key == .globe }, globe)
            for x in stride(from: 1.0, to: 440, by: 7) { for y in stride(from: 1.0, to: 222, by: 9) { XCTAssertEqual(p.spots.filter { $0.touch.contains(CGPoint(x: x, y: y)) }.count, 1, "\(x) \(y)") } }
        } }
    }
}

final class BoxTests: XCTestCase {
    final class Box: NSObject { var id: NSUUID?; @objc func documentIdentifier() -> NSUUID? { id } }
    func testNoBoxIsNotACrash() {
        let b = Box(); XCTAssertNil(Typing.boxID(b)); XCTAssertNil(Typing.boxID(NSObject()))
        let id = UUID(); b.id = id as NSUUID; XCTAssertEqual(Typing.boxID(b), id.uuidString)
    }
}
