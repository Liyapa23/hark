import XCTest
import SQLite3
@testable import HarkCore

final class StoreTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("hark-test-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testHistory() throws {
        let s = try Store(folder: dir)
        try s.add(raw: "a", text: "Old one here", app: "Notes", seconds: 2, waitMs: 150, at: Date(timeIntervalSinceNow: -40 * 86400))
        let id = try s.add(raw: "um b", text: "It's 100% \"done\"; DROP TABLE history", app: "Slack", seconds: 3, waitMs: 170)
        XCTAssertEqual(try s.history().map(\.app), ["Slack", "Notes"])
        XCTAssertEqual(try s.history(matching: "100%").count, 1)
        XCTAssertEqual(try s.history(matching: "%").count, 1)
        try s.updateText(id, "Fixed now")
        let st = try s.stats()
        XCTAssertEqual([st.words, st.wordsThisWeek, st.count, st.typicalWaitMs], [5, 2, 2, 170])
        try s.deleteHistory(before: Date(timeIntervalSinceNow: -30 * 86400))
        XCTAssertEqual(try s.history().count, 1)
        try s.deleteHistory(); XCTAssertEqual(try s.history().count, 0)
        let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("hark.sqlite").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }
    func testTeachMerges() throws {
        let s = try Store(folder: dir)
        try s.teach("Beehiiv", heard: ["be here"]); try s.teach("Beehiiv", heard: ["Be Here", "bee hive"]); try s.teach("  ")
        XCTAssertEqual(try s.terms().map(\.heard), [["be here", "bee hive"]])
    }
    func testFlowImport() throws {
        let s = try Store(folder: dir)
        let f = dir.appendingPathComponent("flow copy.sqlite")
        var db: OpaquePointer?; sqlite3_open(f.path, &db)
        sqlite3_exec(db, "CREATE TABLE Dictionary(phrase TEXT, replacement TEXT, isDeleted INT); INSERT INTO Dictionary VALUES('Northside',NULL,0),('hub spot','HubSpot',0),('gone','x',1)", nil, nil, nil)
        sqlite3_close(db)
        XCTAssertEqual(try s.importFlowDictionary(from: f), 2)
        XCTAssertEqual(try s.importFlowDictionary(from: f), 2)
        XCTAssertEqual(try s.terms().map(\.write), ["HubSpot", "Northside"])
        XCTAssertThrowsError(try s.importFlowDictionary(from: dir.appendingPathComponent("nope")))
    }
}
