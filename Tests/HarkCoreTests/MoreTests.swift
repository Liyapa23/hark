import XCTest
import SQLite3
@testable import HarkCore

final class StyleTests: XCTestCase {
    let plain: (String) -> Bool = { !["Megan", "London"].contains($0) }
    func testStyles() {
        let s = "Thanks for today. I'll see you in London. Megan is coming."
        XCTAssertEqual(Style.formal.apply(to: s, ordinary: plain), s)
        XCTAssertEqual(Style.casual.apply(to: s, ordinary: plain), "Thanks for today. I'll see you in London. Megan is coming")
        XCTAssertEqual(Style.veryCasual.apply(to: s, ordinary: plain), "thanks for today. I'll see you in London. Megan is coming")
        XCTAssertEqual(Style.excited.apply(to: s, ordinary: plain), "Thanks for today! I'll see you in London. Megan is coming!")
        XCTAssertEqual(Style.casual.apply(to: "Wait...", ordinary: plain), "Wait...")
        XCTAssertEqual(Style.casual.apply(to: "Are you free?", ordinary: plain), "Are you free?")
        XCTAssertEqual(Style.casual.apply(to: Array(repeating: "Yes it is.", count: 11).joined(separator: " "), ordinary: plain).suffix(1), ".")
        for st in Style.allCases { XCTAssertEqual(st.apply(to: "", ordinary: plain), "") }
    }
    func testStyleLeavesNamesAndSnippetsAlone() {
        let c = Cleaner(terms: [Term(write: "HubSpot")], snippets: [Snippet(trigger: "my address", text: "1 High Street.\nLondon.")], options: .init(style: .veryCasual)) { _ in true }
        XCTAssertEqual(c.clean("Hub spot is down. Send it to my address."), "HubSpot is down. send it to 1 High Street.\nLondon.")
        XCTAssertEqual(c.clean("My address."), "1 High Street.\nLondon.")
    }
    func testSnippetTextIsNotCleaned() {
        let c = Cleaner(snippets: [Snippet(trigger: "sign off", text: "Best,  um\n\n\nJo $1")])
        XCTAssertEqual(c.clean("Sign off."), "Best,  um\n\n\nJo $1")
    }
    func testPlaces() {
        XCTAssertEqual(Place.of(bundle: "com.tinyspeck.slackmacgap"), .work); XCTAssertEqual(Place.of(bundle: "net.whatsapp.WhatsApp"), .personal)
        XCTAssertEqual(Place.of(bundle: "com.google.Chrome", title: "Inbox (3) - Gmail"), .email); XCTAssertEqual(Place.of(bundle: "com.google.Chrome", title: "BBC News"), .other)
        XCTAssertNil(Place.of(bundle: "com.apple.Terminal")); XCTAssertEqual(Place.of(bundle: "com.apple.Notes"), .other)
    }
}

final class MeetingTests: XCTestCase {
    func testLinesEndAtAPause() {
        var c = LineCutter(), m: [LineCutter.Move] = []
        for l in [Float](repeating: 0, count: 5) + [Float](repeating: 0.05, count: 20) + [Float](repeating: 0, count: 12) { m.append(c.hear(l, 0.1)) }
        XCTAssertEqual(m.filter { $0 == .begin }.count, 1); XCTAssertTrue((33...34).contains(m.firstIndex(of: .cut) ?? 0)); XCTAssertEqual(m.last, .wait)
        var d = LineCutter(), cuts = 0; for _ in 0..<1300 { if d.hear(0.05, 0.1) == .cut { cuts += 1 } }; XCTAssertEqual(cuts, 2)
    }
    func testEcho() {
        XCTAssertTrue(Meeting.isEcho("we should ship it on Friday", of: ["I think we should ship it on Friday then."])); XCTAssertFalse(Meeting.isEcho("no let's wait until Monday", of: ["We should ship it on Friday."]))
        XCTAssertFalse(Meeting.isEcho("yes", of: ["yes"]))
    }
    func testKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hark-test-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        let s = try Store(folder: dir); var m = Meeting(title: "Plan", lines: [.init(me: true, at: 1, text: "Hi"), .init(me: false, at: 2, text: "Hello")]); try s.save(m); m.summary = "x"; try s.save(m)
        XCTAssertEqual(try s.meetings().first?.transcript, "Me: Hi\nOthers: Hello"); XCTAssertEqual(try s.meetings().map(\.summary), ["x"]); try s.deleteMeeting(m.id); XCTAssertTrue(try s.meetings().isEmpty)
    }
}

final class CommandTests: XCTestCase {
    func testSearch() {
        XCTAssertEqual(Command.search(in: "Search for train times to Leeds."), "train times to Leeds"); XCTAssertEqual(Command.search(in: "Google the weather"), "the weather")
        XCTAssertNil(Command.search(in: "Make this shorter")); XCTAssertNil(Command.search(in: "Write a note about search for meaning"))
    }
    func testOnlyNamesAreOffered() {
        let plain: (String) -> Bool = { ["be", "here", "monday", "tuesday", "their", "there"].contains($0.lowercased()) }
        XCTAssertTrue(Learn.looksLikeName(.init(heard: "Brightwel", write: "Brightwell"), ordinary: plain)); XCTAssertTrue(Learn.looksLikeName(.init(heard: "hubspot", write: "HubSpot"), ordinary: plain))
        XCTAssertFalse(Learn.looksLikeName(.init(heard: "Monday", write: "Tuesday"), ordinary: plain)); XCTAssertFalse(Learn.looksLikeName(.init(heard: "their", write: "there"), ordinary: plain)); XCTAssertFalse(Learn.looksLikeName(.init(heard: "cat", write: "Brightwell"), ordinary: plain))
    }
}

final class StoreMoreTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("hark-test-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testSnippets() throws {
        let s = try Store(folder: dir)
        try s.save(Snippet(trigger: "Sign off", text: "one")); try s.save(Snippet(trigger: "sign off", text: "two"))
        XCTAssertEqual(try s.snippets().map(\.text), ["two"])
        XCTAssertThrowsError(try s.save(Snippet(trigger: String(repeating: "a", count: 61), text: "x"))); XCTAssertThrowsError(try s.save(Snippet(trigger: " ", text: "x")))
    }
    func testAnOlderFileKeepsItsHistory() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var db: OpaquePointer?; sqlite3_open(dir.appendingPathComponent("hark.sqlite").path, &db)
        sqlite3_exec(db, "CREATE TABLE history(id INTEGER PRIMARY KEY, at REAL NOT NULL, raw TEXT NOT NULL, text TEXT NOT NULL, app TEXT NOT NULL, seconds REAL NOT NULL, wait_ms INTEGER NOT NULL, words INTEGER NOT NULL); INSERT INTO history VALUES(1,\(Date().timeIntervalSince1970),'um hello there','Hello there','Mail',2,150,2)", nil, nil, nil); sqlite3_close(db)
        for _ in 0..<2 {   // opening twice must not count twice
            let s = try Store(folder: dir), i = try s.insights()
            XCTAssertEqual(try s.history().map(\.text), ["Hello there"]); XCTAssertNil(try s.history()[0].before)
            XCTAssertEqual([i.words, i.dictations, i.streak], [2, 1, 1]); XCTAssertEqual(try s.transforms().map(\.slot), [1, 2])
        }
    }
    func testInsights() throws {
        let s = try Store(folder: dir), now = Date(), day = 86400.0
        for (n, w) in [(1, 100), (2, 50), (3, 10), (6, 5), (7, 5), (8, 5), (9, 5)] { try s.count(words: w, seconds: 30, app: n == 1 ? "Mail" : "Notes", fixes: 1, at: now.addingTimeInterval(-Double(n) * day)) }
        var i = try s.insights(now: now); XCTAssertEqual([i.words, i.streak, i.longestStreak, i.fixes], [180, 3, 4, 7]); XCTAssertEqual(i.apps.first?.name, "Mail"); XCTAssertEqual(i.wordsPerMinute, 51)
        try s.count(words: 1, seconds: 1, app: "Mail", fixes: 0, at: now); i = try s.insights(now: now); XCTAssertEqual(i.streak, 4)
        try s.deleteHistory(); XCTAssertEqual(try s.insights(now: now).words, 181)
    }
    func testRewriteCanBeUndoneAndRedone() throws {
        let s = try Store(folder: dir); try s.add(raw: "a", text: "after", app: "", seconds: 1, waitMs: 1, before: "earlier")
        try s.swapRewrite(try s.history()[0]); XCTAssertEqual(try s.history()[0].text, "earlier"); try s.swapRewrite(try s.history()[0]); XCTAssertEqual(try s.history()[0].text, "after")
    }
    func testMovingToAnotherDevice() throws {
        let a = try Store(folder: dir.appendingPathComponent("a")), b = try Store(folder: dir.appendingPathComponent("b"))
        try a.teach("HubSpot", heard: ["hub spot"]); try a.save(Snippet(trigger: "sign off", text: "Best, Jo")); try a.save(Transform(id: "mine", name: "Mine", prompt: "x", slot: 3))
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        try a.save(Note(id: "n", body: "newer", made: t0, edited: t0.addingTimeInterval(60))); try b.save(Note(id: "n", body: "older", made: t0, edited: t0)); try b.save(Note(id: "only", body: "stays"))
        try b.save(Transform(id: "theirs", name: "Theirs", prompt: "y", slot: 3))
        let one = try b.bring(in: a.export()), two = try b.bring(in: a.export())
        XCTAssertEqual([one.words, one.snippets, one.notes, two.words, two.snippets, two.notes], [1, 1, 1, 0, 0, 0])
        XCTAssertEqual(try b.terms().map(\.write), ["HubSpot"]); XCTAssertEqual(try b.snippets().count, 1); XCTAssertEqual(try b.notes().map(\.body).sorted(), ["newer", "stays"])
        XCTAssertEqual(try b.transforms().map(\.slot), [1, 2, 3, 4])
        XCTAssertThrowsError(try b.bring(in: Data("{}".utf8)))
    }
}
