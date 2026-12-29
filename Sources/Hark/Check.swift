import AppKit
import AVFoundation
import HarkCore
import SwiftUI

/// `Hark --check clip.wav …` plays recordings through the real dictation path at speaking speed and prints the
/// text and the wait. No microphone, no clipboard, no history.
enum Check {
    static func run(_ files: [String]) async {
        let r = Recogniser()
        let live = !files.contains("--no-live")
        do {
            let t0 = Date(); try await r.load(live: live)
            print("model loaded in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            let cleaner = Cleaner(terms: [Term(write: "HubSpot"), Term(write: "Beehiiv", heard: ["bee hive", "beehive"])])
            for path in files where path.hasSuffix(".wav") {
                // Same steps as the microphone: small float pieces at the file's own rate, changed to the model's format.
                let fmt = r.format!, f = try AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatFloat32, interleaved: false)
                guard f.processingFormat.channelCount == 1, let change = Resampler(from: f.processingFormat, to: fmt) else { print("\(path): needs one channel"); continue }
                if let i = files.firstIndex(of: "--idle"), let s = Double(files[i + 1]) { try await Task.sleep(for: .seconds(s)) }
                let take = r.take(live: live)!, begin = Date(), first = First()
                take.begin { _ in first.mark(begin) }
                let n = AVAudioFrameCount(f.processingFormat.sampleRate * 0.02); var k = 0.0
                while f.framePosition < f.length {
                    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n)!; try f.read(into: b, frameCount: n); if let o = change.convert(b) { take.feed(o) }; k += 1
                    let due = begin.addingTimeInterval(k * 0.02).timeIntervalSinceNow; if due > 0 { try await Task.sleep(for: .seconds(due)) }
                }
                let t = CFAbsoluteTimeGetCurrent()
                if let o = change.convert(nil) { take.feed(o) }
                let raw = try await take.finish(), mid = CFAbsoluteTimeGetCurrent(), text = cleaner.clean(raw), end = CFAbsoluteTimeGetCurrent()
                print(String(format: "%@ | %.1f s of speech | model %d ms + clean-up %.1f ms | first word on screen %d ms\n   %@", (path as NSString).lastPathComponent, k * 0.02, Int((mid - t) * 1000), (end - mid) * 1000, first.ms, text.replacingOccurrences(of: "\n", with: "⏎")))
                if files.contains("--raw") { print("   raw: \(raw)") }
                r.warm(live: live)
            }
            var u = rusage(); getrusage(RUSAGE_SELF, &u); print("peak memory \(u.ru_maxrss / 1_048_576) MB")
        } catch { print("FAILED: \(error.localizedDescription)") }
    }
    final class First: @unchecked Sendable { var ms = -1; private let l = NSLock(); func mark(_ b: Date) { l.withLock { if ms < 0 { ms = Int(Date().timeIntervalSince(b) * 1000) } } } }
}

/// `Hark --check-meeting mine.wav theirs.wav` runs two recordings through the meeting path at once, twice as fast as speech.
enum MeetingCheck {
    static func run(_ files: [String]) async {
        do {
            let r = Recogniser(); try await r.load(live: false)
            let liners = ["Me", "Others"].map { who in Liner(r) { at, s in print("\(who) \(clock(at)) \(s)") }! }
            await withTaskGroup(of: Void.self) { g in for (l, path) in zip(liners, files) { g.addTask {
                guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatFloat32, interleaved: false) else { print("cannot read \(path)"); return }
                let n = AVAudioFrameCount(f.processingFormat.sampleRate * 0.02)
                while f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n), (try? f.read(into: b, frameCount: n)) != nil { l.hear(b); try? await Task.sleep(for: .milliseconds(10)) }
                await l.finish()
            } } }
        } catch { print("FAILED: \(error.localizedDescription)") }
    }
}

/// `Hark --check-paste` tries the paste step on a private clipboard and a text box that is never shown.
@MainActor
enum PasteCheck {
    static func run() async -> Bool {
        let board = NSPasteboard(name: .init("hark.check.\(ProcessInfo.processInfo.processIdentifier)")), box = NSTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
        defer { board.releaseGlobally() }
        var ok = true
        func expect(_ what: String, _ good: Bool) { print(good ? "  ok    " : "  FAILED", what); ok = ok && good }
        func fill() { board.clearContents(); let a = NSPasteboardItem(), b = NSPasteboardItem(); a.setString("old text", forType: .string); a.setString("<b>old</b>", forType: .html); b.setData(Data([1, 2, 3]), forType: .png); board.writeObjects([a, b]) }
        func whole() -> Bool { let i = board.pasteboardItems ?? []; return i.count == 2 && i[0].string(forType: .string) == "old text" && i[0].string(forType: .html) == "<b>old</b>" && i[1].data(forType: .png) == Data([1, 2, 3]) }

        fill()
        let p = Paster(board: board) { box.readSelection(from: board) }
        p.remember()
        let text = "Café, “quotes” 👍🏽\nsecond line"
        let r = await p.paste(text)
        if case .pasted(let ms) = r { expect("pasted after \(ms) ms", box.string == text) } else { expect("pasted", false) }
        try? await Task.sleep(for: .milliseconds(500)); expect("clipboard put back, with formatting and picture", whole())
        _ = await p.paste("again"); try? await Task.sleep(for: .milliseconds(500)); expect("second paste straight after also works", box.string.hasSuffix("again") && whole())

        fill(); _ = await p.paste("x"); board.clearContents(); board.setString("copied by you", forType: .string)
        try? await Task.sleep(for: .milliseconds(500)); expect("something you copy meanwhile is kept", board.string(forType: .string) == "copied by you")

        fill(); let deaf = Paster(board: board) {}
        let l = await deaf.paste("kept"); expect("with no text box, the text stays on the clipboard", l == .leftOnClipboard && board.string(forType: .string) == "kept")
        board.clearContents(); let e = Paster(board: board) { box.readSelection(from: board) }
        _ = await e.paste("y"); try? await Task.sleep(for: .milliseconds(500)); expect("an empty clipboard stays empty", board.string(forType: .string) == nil)
        return ok
    }
}

/// `open -n -a Hark --args --check-live` presses the real talk key for a moment and follows it all the way through,
/// using the installed app's own permissions. It saves no sound and does not touch your clipboard or history.
@MainActor
enum LiveCheck {
    /// `--check-tap`: only sends a quick press, so the copy of Hark that is already running has to answer it.
    static func tap(_ key: TalkKey) async {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key.code), keyDown: down)!
            e.type = .flagsChanged; e.flags = CGEventFlags(rawValue: down ? key.mask : 0); e.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(80))
        }
    }
    static func run() async {
        let id = ProcessInfo.processInfo.processIdentifier, suite = "hark.live.\(id)"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let board = NSPasteboard(name: .init(suite)), box = NSTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
        let m = Model(store: try! Store(folder: tmp), defaults: UserDefaults(suiteName: suite)!, paster: Paster(board: board) { box.readSelection(from: board) })
        m.sounds = false
        Log.note("---- live check, key \(m.talkKey.rawValue)")
        await m.launch()
        let bar = BarPanel(model: m)
        func press(_ down: Bool) {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(m.talkKey.code), keyDown: down)!
            e.type = .flagsChanged; e.flags = CGEventFlags(rawValue: down ? m.talkKey.mask : 0); e.post(tap: .cgSessionEventTap)
        }
        for _ in 0..<2 {
            press(true); try? await Task.sleep(for: .milliseconds(250)); Log.note("while held: \(m.phase), bar showing \(bar.isShowing)")
            try? await Task.sleep(for: .milliseconds(1500)); press(false)
            try? await Task.sleep(for: .milliseconds(1200)); Log.note("after: \(m.phase)")
        }
        Log.note("---- live check done"); Log.flush()
        board.releaseGlobally(); try? FileManager.default.removeItem(at: tmp); UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// `Hark --shots folder` draws each screen with made-up text and saves pictures, for checking the design.
@MainActor
enum Shots {
    static func take(into folder: String) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hark-shots-\(ProcessInfo.processInfo.processIdentifier)")
        let suite = "hark.shots.\(ProcessInfo.processInfo.processIdentifier)"
        let store = try! Store(folder: tmp), m = Model(store: store, defaults: UserDefaults(suiteName: suite)!)
        for (i, e) in [("The deck is ready. Can you check slide four before we send it?", "Mail"), ("Thanks for today. I'll send the photographs over in the morning.", "Messages"), ("Put the interview clips in one folder, then organise them by speaker.", "Notes")].enumerated() {
            try! store.add(raw: e.0, text: e.0, app: e.1, seconds: 4, waitMs: 180 + i * 12, at: Date(timeIntervalSinceNow: Double(-i) * 1500))
        }
        try! store.teach("Beehiiv", heard: ["bee hive", "be hive"]); try! store.teach("HubSpot"); try! store.teach("https://example.com/book", heard: ["my booking link"])
        try! store.save(Snippet(trigger: "my sign off", text: "Best wishes,\nJo")); try! store.save(Snippet(trigger: "studio address", text: "Unit 4, 12 Example Street, London"))
        try! store.save(Note(body: "Questions for Thursday\nWhat changed since we last spoke?\nWho decides, and by when?", pinned: true)); try! store.save(Note(body: "Packing list\nTwo cameras, spare cards, tripod", edited: Date(timeIntervalSinceNow: -7200)))
        for i in 0..<150 where (i * 7) % 5 != 3 { try! store.count(words: (i * 137) % 900 + 40, seconds: Double((i * 137) % 900 + 40) / 2.4, app: ["Mail", "Slack", "Notes", "Messages"][i % 4], fixes: i % 9, at: Date(timeIntervalSinceNow: -Double(i) * 86400)) }
        try! store.save(Meeting(title: "Planning call", seconds: 1830, lines: [.init(me: true, at: 4, text: "Shall we start with the dates?"), .init(me: false, at: 9, text: "Yes. The venue can do the twelfth or the nineteenth."), .init(me: true, at: 17, text: "The nineteenth is better for us.")], summary: "**Summary**\nThe event moves to the nineteenth.\n\n**To do**\nConfirm the venue."))
        m.meetings.refresh(); m.hints = [.init(write: "Brightwell", heard: "bright well")]
        m.refresh()
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        Task {
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for p in Page.allCases {
                    m.micAllowed = p != .home || dark; m.keysAllowed = m.micAllowed; m.modelReady = true
                    let w = AppDelegate.makeWindow(MainView(model: m, page: p)); w.setFrameOrigin(.init(x: 40, y: 60)); w.orderBack(nil)
                    try? await Task.sleep(for: .milliseconds(350))
                    save(w.contentView!, "\(folder)/\(p.rawValue.lowercased())-\(dark ? "dark" : "light").png"); w.orderOut(nil)
                }
                m.level = 0.06; m.words = "Can you check slide four before we send it"; m.handsFree = dark
                for (name, ph) in [("bar", Model.Phase.listening), ("bar-rest", .idle), ("bar-undo", .cancelled), ("bar-done", .rewritten), ("bar-working", .working("Polish"))] {
                m.phase = ph
                let v = NSHostingView(rootView: BarView(model: m).frame(width: 620, height: 90).background(Look.ground)); v.frame = .init(x: 0, y: 0, width: 620, height: 90)
                let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = v; w.setFrameOrigin(.init(x: 40, y: 60)); w.orderBack(nil)
                try? await Task.sleep(for: .milliseconds(350)); save(v, "\(folder)/\(name)-\(dark ? "dark" : "light").png"); w.orderOut(nil)
                }
            }
            try? FileManager.default.removeItem(at: tmp); UserDefaults.standard.removePersistentDomain(forName: suite)
            exit(0)
        }
    }
    /// Pictures our own window as macOS draws it. An app may always picture its own windows, so this needs no permission.
    private static func save(_ v: NSView, _ path: String) {
        typealias F = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let w = v.window, let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let img = unsafeBitCast(sym, to: F.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(w.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue)
        guard let cg = img?.takeRetainedValue() else { print("no picture for \(path)"); return }
        try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
