import UIKit
import XCTest

final class FixerTests: XCTestCase {
    /// The same checker the keyboard uses, in British English.
    static let real: Fixer = {
        let c = UITextChecker()
        return Fixer(isWord: { c.knows($0) }, guesses: { c.ideas($0) })
    }()
    private func best(_ s: String, _ f: Fixer = real) -> String? { f.look(before: s, after: nil)?.best }

    func testFindsTheWord() {
        XCTAssertEqual(Fixer.word(before: "see teh", after: nil)?.word, "teh"); XCTAssertEqual(Fixer.word(before: "I dont", after: " know")?.word, "dont"); XCTAssertEqual(Fixer.word(before: "(teh", after: nil)?.word, "teh")
        for (b, a) in [("me@exmaple", nil), ("@liek", nil), ("#thnig", nil), ("example.cmo", nil), ("a/pth", nil), ("4th", nil), ("te", "h"), ("teh ", nil), ("", nil), ("snake_caes", nil)] as [(String, String?)] { XCTAssertNil(Fixer.word(before: b, after: a), b) }
        XCTAssertTrue(Fixer.word(before: "Yes. teh", after: nil)!.starts); XCTAssertFalse(Fixer.word(before: "Yes teh", after: nil)!.starts)
    }
    func testCapitals() {
        XCTAssertEqual(best("Teh"), "The"); XCTAssertEqual(best("see teh"), "the"); XCTAssertEqual(best("and i"), "I"); XCTAssertEqual(best("i'm"), "I'm"); XCTAssertEqual(best("on monday"), "Monday")
        for s in ["the TEHS", "an iPhnoe", "met Jonh", "with Saoirse"] { XCTAssertNil(Self.real.look(before: s, after: nil), s) }
    }
    func testOwnWordsAndReplacements() {
        var f = Self.real; f.own = ["Brightwell", "Saoirse"]; f.short = ["omw": "On my way!"]
        XCTAssertEqual(best("ask brightwell", f), "Brightwell"); XCTAssertEqual(best("ask brigthwell", f), "Brightwell"); XCTAssertEqual(best("saoirse", f), "Saoirse"); XCTAssertEqual(best("omw", f), "On my way!")
        XCTAssertNil(f.look(before: "Brightwell", after: nil))
        f.kept = ["teh"]; XCTAssertNil(f.look(before: "teh", after: nil))
    }
    func testNearKeysCostLess() {
        XCTAssertLessThan(Fixer.cost("hellp", "hello"), Fixer.cost("hellq", "hello")); XCTAssertLessThan(Fixer.cost("dont", "don't"), 0.2); XCTAssertEqual(Fixer.cost("same", "same"), 0)
        XCTAssertTrue(Fixer.near("g", "h")); XCTAssertFalse(Fixer.near("q", "p"))
    }

    /// Words people really misspell, and slips of the thumb. Prints every miss.
    func testSlips() {
        let t = """
        recieve receive|definately definitely|seperate separate|tommorow tomorrow|tomorow tomorrow|untill until|beleive believe|wierd weird|freind friend|becuase because|becasue because|thier their|occured occurred|neccessary necessary|accomodate accommodate|acheive achieve|adress address|arguement argument|begining beginning|calender calendar|collegue colleague|comming coming|commitee committee|concious conscious|enviroment environment|existance existence|foriegn foreign|goverment government|grammer grammar|happend happened|immediatly immediately|independant independent|interupt interrupt|knowlege knowledge|liason liaison|libary library|maintainance maintenance|neice niece|noticable noticeable|occassion occasion|peice piece|posession possession|prefered preferred|privelege privilege|probly probably|publically publicly|reccomend recommend|refered referred|relevent relevant|remeber remember|rember remember|restaraunt restaurant|seige siege|succesful successful|suprise surprise|tounge tongue|truely truly|unfortunatly unfortunately|wich which|writting writing|color colour|favorite favourite|organisaton organisation
        hellp hello|thsi this|taht that|wiht with|jsut just|whta what|knwo know|woudl would|shoudl should|coudl could|abotu about|thign thing|thikn think|peopel people|litle little|rihgt right|agian again|firts first|goign going|lookign looking|meetign meeting|gerat great|graet great|grest great|thabks thanks|thanls thanks|tganks thanks|pleade please|plesse please|plase please|tomottow tomorrow|todsy today|morninh morning|eveming evening|yesterdat yesterday|weekwnd weekend|availsble available|mesage message|messgae message|phonr phone|numbet number|workinh working|anythinh anything|somethinf something|everythign everything|togehter together|alreday already|alwyas always|reallu really|proably probably|differnt different|questiom question|intrested interested|buisness business|proejct project|compnay company|schedual schedule|lunhc lunch|dinenr dinner|cofee coffee|youy you|adn and|dont don't|cant can't|youre you're|im I'm|thats that's|alot a lot|wont won't|didnt didn't
        """
        score("SLIPS", t, atLeast: 0.9)
    }
    /// Kept apart from the list above, which the rules were tuned on.
    func testFreshSlips() {
        score("FRESH", """
        absense absence|agressive aggressive|apparant apparent|basicly basically|busines business|catagory category|cemetary cemetery|collaegue colleague|completly completely|curiousity curiosity|desparate desperate|dissapoint disappoint|excercise exercise|facinating fascinating|finaly finally|foward forward|garantee guarantee|harrass harass|humourous humorous|hygeine hygiene|inteligent intelligent|jewelery jewellery|liesure leisure|millenium millennium|misspel misspell|occurence occurrence|parliment parliament|persistant persistent|personel personnel|posible possible|potatos potatoes|questionaire questionnaire|religous religious|resistence resistance|rythm rhythm|sentance sentence|speach speech|strenght strength|supercede supersede|surprize surprise|tendancy tendency|vaccuum vacuum|vegtable vegetable|center centre|analyze analyse|traveling travelling|organize organise|behavior behaviour|catalog catalogue
        tge the|ajd and|yoi you|fpr for|witj with|frim from|havw have|thwy they|thid this|whem when|theie their|wprk work|tjme time|kmow know|gpod good|jyst just|mske make|likw like|loik look|cpming coming|bettwr better|sendimg sending|friemd friend|dinnee dinner|tonihgt tonight|mornign morning|offcie office|emial email|clinet client|moeny money|chnage change|plaese please|sohuld should|qucik quick|resposne response|updaet update|weekedn weekend|problme problem|minuets minutes|scheudle schedule|invocie invoice|confrim confirm|avialable available|tommrow tomorrow|thnaks thanks|mewting meeting|vidoe video|intervew interview|sponsership sponsorship|foudner founder
        """, atLeast: 0.8)
    }
    private func score(_ name: String, _ t: String, atLeast: Double) {
        let pairs = t.split(whereSeparator: { $0 == "|" || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { p -> (String, String) in let i = p.firstIndex(of: " ")!; return (String(p[..<i]), String(p[p.index(after: i)...])) }
        var right = 0, wrong: [String] = [], left: [String] = [], slow = 0.0; let t0 = Date()
        for (a, b) in pairs { let s = Date(), f = Self.real.look(before: "see " + a, after: nil); slow = max(slow, Date().timeIntervalSince(s)); if f?.best == b { right += 1 } else if let x = f?.best { wrong.append("\(a)→\(x)") } else { left.append("\(a)[\(f?.others.joined(separator: ",") ?? "")]") } }
        print("\(name) \(right) of \(pairs.count), \(Int(Date().timeIntervalSince(t0) * 1000 / Double(pairs.count))) ms each, slowest \(Int(slow * 1000))\n\(name) WRONG \(wrong)\n\(name) LEFT \(left)")
        XCTAssertGreaterThan(Double(right) / Double(pairs.count), atLeast); XCTAssertLessThan(wrong.count, pairs.count / 20)
    }
    /// Good writing must come through untouched.
    func testLeavesGoodWritingAlone() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: here.appendingPathComponent("README.md"), encoding: .utf8) + """
         Shall we organise the programme at the theatre, or cancel the grey one? The colour looks great whilst it's drying. I'd queue for hours. Mum's cheque hasn't cleared, so I'll pop round on Tuesday with a fiver. Cheers mate, ta. He's knackered. The kids' trainers are gorgeous. Gonna grab a coffee, wanna come? Haha yeah, lol. Hmm ok. We'll analyse the data in the lab. Its lead singer was ill, and well, she'd already met them. Pitch deck, seed round, fintech, startup, podcast, newsletter, app, emoji, wifi, selfie, hashtag, website, blog, vlog, Instagram.
        """
        var changed: [String] = [], n = 0, before = ""
        for piece in page.split(whereSeparator: \.isWhitespace) {
            let w = String(piece); before += w.trimmingCharacters(in: .punctuationCharacters); n += 1
            if let b = Self.real.look(before: before, after: nil)?.best { changed.append("\(w)→\(b)") }
            before = String((before + (w.last.map { ".!?".contains($0) } == true ? ". " : " ")).suffix(60))
        }
        print("GOOD \(n) words, changed \(changed)")
        XCTAssertLessThan(changed.count, n / 150)
    }
}
