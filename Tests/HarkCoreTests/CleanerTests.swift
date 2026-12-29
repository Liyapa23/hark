import XCTest
@testable import HarkCore

final class CleanerTests: XCTestCase {
    let ordinary: Set<String> = ["be", "here", "bright", "well", "the", "long", "way", "oak", "bee", "hive", "lantern", "lanterns", "slash", "i'll", "at", "noon"]
    func c(_ s: String, _ t: [Term] = [], _ o: CleanOptions = .init()) -> String {
        Cleaner(terms: t, options: o, isOrdinaryWord: { self.ordinary.contains($0.lowercased()) }).clean(s)
    }

    func testFillers() {
        XCTAssertEqual(c("Um, we should go."), "We should go.")
        XCTAssertEqual(c("I think, um, we should go."), "I think we should go.")
        XCTAssertEqual(c("So um we should, uh, go erm now."), "So we should go now.")
        XCTAssertEqual(c("Um. Let's go."), "Let's go.")
        XCTAssertEqual(c("That works. Uh, send it."), "That works. Send it.")
        XCTAssertEqual(c("It's, er, fine."), "It's fine.")
        XCTAssertEqual(c("Um"), "")
        XCTAssertEqual(c("Umm... okay then."), "Okay then.")
    }
    func testFillersLeaveRealWordsAlone() {
        for s in ["The ER was full.", "Umbrella, summer, herm and hummus.", "She works at UM.", "The error was mine.", "Use tools, e.g. the camera, i.e. ours."] {
            XCTAssertEqual(c(s), s)
        }
    }
    func testStutters() {
        XCTAssertEqual(c("I went to the the shop."), "I went to the shop.")
        XCTAssertEqual(c("I, I think it's it's fine."), "I think it's fine.")
        XCTAssertEqual(c("It was very very good and he had had enough."), "It was very very good and he had had enough.")
    }
    func testPauseAfterJoiningWord() {
        XCTAssertEqual(c("Check the list and? Send it to Megan."), "Check the list and send it to Megan.")
        XCTAssertEqual(c("I met her and. Megan agreed."), "I met her and Megan agreed.")
        XCTAssertEqual(c("Who did you send it to? Then stop."), "Who did you send it to? Then stop.")
    }
    func testPounds() {
        XCTAssertEqual(c("It is 12,500 pounds, or 3.5 million pounds a year."), "It is £12,500, or £3.5 million a year.")
        XCTAssertEqual(c("Buy 2 pounds of flour. Pounds sterling."), "Buy 2 pounds of flour. Pounds sterling.")
    }
    func testCommands() {
        XCTAssertEqual(c("Hi Megan, new line, thanks for today."), "Hi Megan\nThanks for today.")
        XCTAssertEqual(c("First point. New paragraph. Second point."), "First point.\n\nSecond point.")
        XCTAssertEqual(c("We launched a new line of coats."), "We launched a new line of coats.")
        XCTAssertEqual(c("Start a new paragraph for the intro."), "Start a new paragraph for the intro.")
        XCTAssertEqual(c("Send it Monday. Scratch that. Send it Tuesday."), "Send it Tuesday.")
        XCTAssertEqual(c("Hello there. Send it Monday, scratch that, send it Tuesday."), "Hello there. Send it Tuesday.")
        XCTAssertEqual(c("You can scratch that idea."), "You can scratch that idea.")
        XCTAssertEqual(c("Hi, new line, bye.", [], .init(removeFillers: true, spokenCommands: false)), "Hi, new line, bye.")
    }
    func testTerms() {
        let t = [Term(write: "Beehiiv", heard: ["bee hive", "be hive"]), Term(write: "HubSpot"), Term(write: "The Long Way Round", heard: ["the long way round", "long way around"])]
        XCTAssertEqual(c("Put it in bee hive and hub spot.", t), "Put it in Beehiiv and HubSpot.")
        XCTAssertEqual(c("Beehive, bee-hive; hubspot's list.", t), "Beehiiv, Beehiiv; HubSpot's list.")
        XCTAssertEqual(c("Welcome to the long way round.", t), "Welcome to The Long Way Round.")
        XCTAssertEqual(c("I'll be here at noon.", t), "I'll be here at noon.")
        XCTAssertEqual(c("A hubspotter wrote it.", t), "A hubspotter wrote it.")
    }
    func testReplacementIsLiteral() {
        XCTAssertEqual(c("Pay the price tag.", [Term(write: "$1 \\n (x)", heard: ["price tag"])]), "Pay the $1 \\n (x).")
    }
    func testReplacedTextIsNotReplacedAgain() {
        let t = [Term(write: "Oak Fund", heard: ["oak"]), Term(write: "Elm Fund", heard: ["fund"])]
        XCTAssertEqual(c("The oak won.", t), "The Oak Fund won.")
    }
    func testNearMiss() {
        let t = [Term(write: "Brightwell"), Term(write: "Beehiiv"), Term(write: "Lanterne")]
        XCTAssertEqual(c("We met Brightwel today.", t), "We met Brightwell today.")
        XCTAssertEqual(c("Send it from Beehiv.", t), "Send it from Beehiiv.")
        XCTAssertEqual(c("They lanterns here.", t), "They lanterns here.")   // ordinary word, left alone
    }
    func testSnippet() {
        XCTAssertEqual(c("Here is my booking link.", [Term(write: "https://example.com/book?a=1", heard: ["my booking link"])]), "Here is https://example.com/book?a=1.")
    }
    func testFit() {
        XCTAssertEqual(Cleaner.fit("The deck is ready.", after: "I think"), " the deck is ready.")
        XCTAssertEqual(Cleaner.fit("The deck is ready.", after: "Done. "), "The deck is ready.")
        XCTAssertEqual(Cleaner.fit("The deck is ready.", after: "Done."), " The deck is ready.")
        XCTAssertEqual(Cleaner.fit("Megan agrees.", after: "I think "), "Megan agrees.")
        XCTAssertEqual(Cleaner.fit("Megan", after: "("), "Megan")
        XCTAssertEqual(Cleaner.fit("The deck", after: "Hi\n"), "The deck")
        XCTAssertEqual(Cleaner.fit("The deck", after: nil), "The deck")
    }
    func testAwkwardInput() {
        XCTAssertEqual(c("   "), "")
        XCTAssertEqual(c("😀 um yes 👍🏽"), "😀 yes 👍🏽")
        let long = String(repeating: "We should, um, look at the the hub spot list. ", count: 400)
        let t0 = Date()
        _ = c(long, (0..<200).map { Term(write: "Company\($0)Name", heard: ["company \($0) name"]) } + [Term(write: "HubSpot")])
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.5)
    }
}

final class LearnTests: XCTestCase {
    func testLessons() {
        XCTAssertEqual(Learn.lessons(from: "Put it in be here today.", to: "Put it in Beehiiv today."), [.init(heard: "be here", write: "Beehiiv")])
        XCTAssertEqual(Learn.lessons(from: "Ask Jon Davis.", to: "Ask Joanne Davies."), [.init(heard: "Jon Davis", write: "Joanne Davies")])
        XCTAssertEqual(Learn.lessons(from: "Same text.", to: "Same text."), [])
        XCTAssertEqual(Learn.lessons(from: "Short note.", to: "Short note with more added on the end."), [])
    }
}

final class HoldTests: XCTestCase {
    func run(_ steps: [(HoldMachine.Event, Double)]) -> [HoldMachine.Action] {
        var m = HoldMachine(); return steps.flatMap { m.handle($0.0, at: $0.1).actions }
    }
    func testHold() { XCTAssertEqual(run([(.press, 0), (.release, 2)]), [.start, .finish]) }
    func testQuickTapIsNothing() { XCTAssertEqual(run([(.press, 0), (.release, 0.1), (.tick, 0.2), (.tick, 0.6)]), [.start, .cancel]) }
    func testAStartSaidTwice() {
        XCTAssertEqual(Cleaner().clean("Can you? Can you check slide four?"), "Can you check slide four?"); XCTAssertEqual(Cleaner().clean("I think, I think it works."), "I think it works.")
        XCTAssertEqual(Cleaner().clean("Are you sure? Are you sure?"), "Are you sure? Are you sure?"); XCTAssertEqual(Cleaner().clean("Thank you. Thank you for coming."), "Thank you. Thank you for coming.")
    }
    func testControlMeansCommand() { XCTAssertEqual(run([(.press, 0), (.control, 0.2), (.release, 2)]), [.start, .command, .finish]) }
    func testThirdQuickTapCancels() { XCTAssertEqual(run([(.press, 0), (.release, 0.1), (.press, 0.3), (.release, 0.4), (.press, 0.6), (.release, 0.7)]), [.start, .handsFree, .cancel]) }
    func testBarClicks() {
        XCTAssertEqual(run([(.clickStart, 0), (.otherKey, 1), (.clickFinish, 3), (.clickFinish, 4)]), [.start, .handsFree, .finish])
        XCTAssertEqual(run([(.clickStart, 0), (.clickCancel, 3), (.press, 4), (.release, 6)]), [.start, .handsFree, .cancel, .start, .finish])
    }
    func testDoubleTap() { XCTAssertEqual(run([(.press, 0), (.release, 0.1), (.press, 0.3), (.release, 0.4), (.press, 9), (.release, 9.1)]), [.start, .handsFree, .finish]) }
    func testSpaceLocks() { XCTAssertEqual(run([(.press, 0), (.space, 1), (.release, 1.2), (.press, 5), (.release, 5.1)]), [.start, .handsFree, .finish]) }
    func testShortcutCancels() { XCTAssertEqual(run([(.press, 0), (.otherKey, 0.5), (.release, 0.7)]), [.start, .cancel]) }
    func testTypingWhileHandsFreeKeepsGoing() { XCTAssertEqual(run([(.press, 0), (.space, 1), (.release, 1.1), (.otherKey, 2), (.space, 3), (.press, 4)]), [.start, .handsFree, .finish]) }
    func testShiftTidies() { XCTAssertEqual(run([(.press, 0), (.shift, 0.5), (.release, 2)]), [.start, .tidy, .finish]) }
    func testEscape() {
        var m = HoldMachine(); _ = m.handle(.press, at: 0)
        let r = m.handle(.escape, at: 1); XCTAssertEqual(r.actions, [.cancel]); XCTAssertTrue(r.swallow)
        XCTAssertFalse(m.handle(.escape, at: 2).swallow)   // Escape works normally when we are not listening
    }
    func testSpaceIsOnlySwallowedWhenHeld() {
        var m = HoldMachine(); XCTAssertFalse(m.handle(.space, at: 0).swallow)
        _ = m.handle(.press, at: 1); XCTAssertTrue(m.handle(.space, at: 2).swallow); XCTAssertFalse(m.handle(.space, at: 3).swallow)
    }
}
