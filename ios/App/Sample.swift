#if DEBUG
import Foundation
import HarkCore

/// Made-up content for looking at the screens. Launch with -sample. It lives in its own folder, never in the owner's.
enum Sample {
    static func fill(_ s: Store) {
        guard (try? s.stats().count) == 0 else { return }
        let texts = ["Thanks for today. I'll send the plan over on Friday, and we can go through the numbers then.", "Running ten minutes late. Please start without me.", "Could you check the second paragraph before it goes out?",
                     "Buy lemons, oat milk and something for Sunday lunch.", "The train is at 7:42 from platform four."]
        let now = Date()
        for (i, t) in texts.enumerated() { _ = try? s.add(raw: i == 0 ? "Um, thanks for today. I'll send the plan over on Friday, and we can go through the the numbers then." : t, text: t, app: ["Keyboard", "Keyboard", "Hark", "Shortcut", "Keyboard"][i], seconds: 6, waitMs: 320, at: now.addingTimeInterval(Double(-i * 7100) - 300)) }
        for d in 0..<96 where (d * 7 + 3) % 5 != 0 || d < 6 { try? s.count(words: 120 + (d * 97) % 640, seconds: Double(120 + (d * 97) % 640) / 2.4, app: "Keyboard", fixes: d % 9, at: now.addingTimeInterval(Double(-d) * 86400)) }
        for (w, h) in [("Brightwell", ["bright well"]), ("Marlowe & Finch", ["marlow and finch"]), ("Saoirse", ["seer sha", "sersha"]), ("Ystrad", [])] { try? s.teach(w, heard: h) }
        try? s.save(Snippet(trigger: "my booking link", text: "https://example.com/book")); try? s.save(Snippet(trigger: "sign off", text: "Many thanks, and speak soon."))
        for (i, n) in [("Garden plan\nMove the bench under the pear tree. Lavender along the wall, two rows.", true), ("Questions for the builder\nHow long for the roof? Who clears the skip?", false), ("Book club\nChapters nine to fourteen by the 12th.", false)].enumerated() { try? s.save(Note(body: n.0, made: now, edited: now.addingTimeInterval(Double(-i) * 90000), pinned: n.1)) }
    }
}
#endif
