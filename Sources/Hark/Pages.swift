import AppKit
import AVFoundation
import HarkCore
import SwiftUI
import UniformTypeIdentifiers

struct Field: View {
    let label: String, hint: String; @Binding var text: String; var tall = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(Look.soft)
            TextField(hint, text: $text, axis: tall ? .vertical : .horizontal).textFieldStyle(.plain).font(.system(size: 14)).lineLimit(tall ? 3...10 : 1...1)
                .padding(.horizontal, 10).padding(.vertical, 7).background(Look.ground, in: .rect(cornerRadius: 8))
        }
    }
}
struct IconButton: View {
    let icon: String, what: String, go: () -> Void
    init(_ icon: String, _ what: String, _ go: @escaping () -> Void) { self.icon = icon; self.what = what; self.go = go }
    var body: some View { Button(action: go) { Image(systemName: icon).frame(width: 26, height: 24).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Look.soft).help(what).accessibilityLabel(what) }
}
/// Shown wherever a feature needs Apple's writing model and it is off.
struct NeedsWriter: View {
    var body: some View {
        if let p = Writer.problem {
            Plate { HStack(spacing: 12) {
                Rectangle().frame(width: 9, height: 9).foregroundStyle(Look.ink)
                Text(p).font(.system(size: 13)).foregroundStyle(Look.ink); Spacer()
                Button("Open Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!) }.buttonStyle(InkButton())
            }.padding(.horizontal, 16).padding(.vertical, 12) }
        }
    }
}

struct SnippetsPage: View {
    @Bindable var model: Model
    @State private var trigger = ""
    @State private var text = ""
    @State private var editing: Int64 = 0
    var body: some View {
        Heading("Snippets", "Say a short phrase, get the whole thing. Good for addresses, links and sign-offs.")
        Plate { VStack(alignment: .leading, spacing: 12) {
            Field(label: "When I say", hint: "my sign off", text: $trigger); Field(label: "Write", hint: "Best wishes,\nJo", text: $text, tall: true)
            HStack { Button(editing == 0 ? "Add" : "Save") { save() }.buttonStyle(InkButton()).disabled(trigger.trimmingCharacters(in: .whitespaces).isEmpty || text.isEmpty)
                if editing != 0 { Button("Cancel") { clear() }.buttonStyle(QuietButton()) }
                Spacer(); if text.count > 3500 { Text("\(Snippet.longestText - text.count) characters left").font(.system(size: 12)).foregroundStyle(Look.soft) } }
            if editing == 0, !trigger.isEmpty, !trigger.trimmingCharacters(in: .whitespaces).contains(" "), model.isRisky(trigger) { Text("“\(trigger)” is an everyday word, so this would appear in normal sentences too. Two or three words work better.").font(.system(size: 12)).foregroundStyle(Look.soft) }
        }.padding(16) }
        if !model.snippets.isEmpty { Plate { ForEach(Array(model.snippets.enumerated()), id: \.element.id) { i, s in
            if i > 0 { Hair() }
            HStack(alignment: .top, spacing: 14) {
                Text(s.trigger).font(.system(size: 14, weight: .medium)).frame(width: 170, alignment: .leading)
                Text(s.text).font(.system(size: 13)).foregroundStyle(Look.soft).lineLimit(3); Spacer()
                IconButton("pencil", "Edit") { trigger = s.trigger; text = s.text; editing = s.id }
                IconButton("trash", "Delete") { try? model.store.deleteSnippet(s.id); if editing == s.id { clear() }; model.refresh() }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        } } }
    }
    private func clear() { trigger = ""; text = ""; editing = 0 }
    private func save() { do { try model.store.save(Snippet(id: editing, trigger: trigger, text: text)); clear(); model.refresh() } catch { model.notice = "\(error)".contains("UNIQUE") ? "You already have that phrase" : error.localizedDescription } }
}

struct StylePage: View {
    @Bindable var model: Model
    var body: some View {
        Heading("Style", "How your words should look in each kind of app. AI chats and code editors always get plain text.")
        Plate { ForEach(Array(Place.allCases.enumerated()), id: \.element) { i, p in
            if i > 0 { Hair() }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) { Text(p.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Look.ink); Text(p.about).font(.system(size: 12)).foregroundStyle(Look.soft) }
                    Spacer()
                    Picker("", selection: Binding { model.styles[p] ?? .formal } set: { model.styles[p] = $0 }) { ForEach(choices(p)) { Text($0.name).tag($0) } }.labelsHidden().fixedSize().accessibilityLabel(p.name)
                }
                Text((model.styles[p] ?? .formal).example).font(.system(size: 14, design: .serif).italic()).foregroundStyle(Look.ink)
            }.padding(16)
        } }
        VStack(alignment: .leading, spacing: 10) {
            Label2("How much to change")
            Plate { ForEach(Array(Cleanup.allCases.enumerated()), id: \.element) { i, c in
                if i > 0 { Hair() }
                Button { model.cleanup = c } label: {
                    HStack(spacing: 12) {
                        Circle().strokeBorder(Look.ink, lineWidth: model.cleanup == c ? 5 : 1).frame(width: 15, height: 15)
                        VStack(alignment: .leading, spacing: 2) { Text(c.name).font(.system(size: 14)).foregroundStyle(Look.ink); Text(c.about).font(.system(size: 12)).foregroundStyle(Look.soft) }; Spacer()
                    }.padding(.horizontal, 16).padding(.vertical, 11).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(model.cleanup == c ? .isSelected : [])
            } }
            if model.cleanup == .medium { NeedsWriter() }
        }
    }
    private func choices(_ p: Place) -> [Style] { Style.allCases.filter { p == .personal ? $0 != .excited : $0 != .veryCasual } }
}

struct TransformsPage: View {
    @Bindable var model: Model
    @State private var open: String?
    var body: some View {
        HStack(alignment: .top) {
            Heading("Rewrites", "Select text in any app and press the keys. Esc stops it, ⌘Z puts the old text back.")
            Spacer()
            Button("New rewrite") { if let s = free { let t = Transform(name: "New rewrite", prompt: "", slot: s); try? model.store.save(t); model.refresh(); open = t.id } else { model.notice = "Ten is the most. Delete one first" } }.buttonStyle(InkButton())
        }
        NeedsWriter()
        Plate { ForEach(Array(model.transforms.enumerated()), id: \.element.id) { i, t in
            if i > 0 { Hair() }
            if open == t.id { TransformEditor(model: model, t: t) { open = nil }.id(t.id) } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) { Text(t.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Look.ink); Text(t.prompt).font(.system(size: 12)).foregroundStyle(Look.soft).lineLimit(2) }
                    Spacer(); Text("⌃⌥\(t.slot)").font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Look.ink)
                    IconButton("pencil", "Edit") { open = t.id }
                    IconButton("trash", "Delete") { if model.afterEvery == t.id { model.afterEvery = "" }; try? model.store.deleteTransform(t.id); model.refresh() }
                }.padding(.horizontal, 16).padding(.vertical, 11)
            }
        }; if model.transforms.isEmpty { Text("No rewrites.").font(.system(size: 14)).foregroundStyle(Look.soft).padding(16) } }
        Plate { HStack {
            VStack(alignment: .leading, spacing: 2) { Text("Run one after every dictation").font(.system(size: 14)).foregroundStyle(Look.ink); Text("Slower, because the text is rewritten before it is pasted.").font(.system(size: 12)).foregroundStyle(Look.soft) }
            Spacer(); Picker("", selection: $model.afterEvery) { Text("None").tag(""); ForEach(model.transforms) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize()
        }.padding(16) }
        VStack(alignment: .leading, spacing: 10) {
            Label2("Tell it what to do")
            Text("Hold \(model.talkKey.short) and tap Control, then speak. With text selected it changes that text: “make this friendlier”. With nothing selected it writes something new: “write a short thank you to the venue”. “Search for…” opens your browser on Google.").font(.system(size: 13)).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var free: Int? { let used = Set(model.transforms.map(\.slot)); return (Array(1...9) + [0]).first { !used.contains($0) } }
}
struct TransformEditor: View {
    let model: Model, t: Transform, close: () -> Void
    @State private var name: String
    @State private var prompt: String
    @State private var slot: Int
    init(model: Model, t: Transform, close: @escaping () -> Void) { self.model = model; self.t = t; self.close = close; _name = State(initialValue: t.name); _prompt = State(initialValue: t.prompt); _slot = State(initialValue: t.slot) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) { Field(label: "Name", hint: "Shorter", text: $name)
                Picker("", selection: $slot) { ForEach(Array(1...9) + [0], id: \.self) { n in if n == t.slot || !model.transforms.contains(where: { $0.slot == n }) { Text("⌃⌥\(n)").tag(n) } } }.labelsHidden().fixedSize() }
            Field(label: "What should it do?", hint: "Cut this to half the length and keep every name and figure.", text: $prompt, tall: true)
            HStack { Button("Save") { try? model.store.save(Transform(id: t.id, name: name, prompt: prompt, slot: slot)); model.refresh(); close() }.buttonStyle(InkButton()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { if t.prompt.isEmpty { try? model.store.deleteTransform(t.id); model.refresh() }; close() }.buttonStyle(QuietButton()) }
        }.padding(16)
    }
}

struct FiguresPage: View {
    let model: Model
    var body: some View {
        let s = model.insights
        Heading("Figures", "Counted on this Mac. Clearing your history does not change them.")
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .bottom, spacing: 36) { big(s.words.formatted(), "words spoken", 1); big("\(s.streak)", s.streak == 1 ? "day in a row" : "days in a row", 0.62); big(s.wordsPerMinute > 0 ? "\(s.wordsPerMinute)" : "–", "words a minute", 0.38) }
            Days(days: s.days)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).background(Look.black, in: .rect(cornerRadius: 16))
        Plate {
            line("Dictations", s.dictations.formatted()); Hair(); line("Words tidied for you", s.fixes.formatted()); Hair()
            line("Longest run", "\(s.longestStreak) \(s.longestStreak == 1 ? "day" : "days")"); Hair(); line("Time saved against typing at 40 words a minute", saved(s))
        }
        if !s.apps.isEmpty { VStack(alignment: .leading, spacing: 10) {
            Label2("Where you use it")
            Plate { VStack(spacing: 11) { ForEach(s.apps.prefix(8), id: \.name) { a in
                HStack(spacing: 12) { Text(a.name).frame(width: 150, alignment: .leading).lineLimit(1)
                    GeometryReader { g in RoundedRectangle(cornerRadius: 2).fill(Look.ink).frame(width: max(3, g.size.width * Double(a.words) / Double(max(1, s.apps[0].words)))) }.frame(height: 8)
                    Text(a.words.formatted()).monospacedDigit().foregroundStyle(Look.soft).frame(width: 64, alignment: .trailing) }.font(.system(size: 13))
            } }.padding(16) }
        } }
    }
    private func saved(_ s: Insights) -> String { let m = max(0, Double(s.words) / 40 - s.seconds / 60); return m < 60 ? "\(Int(m)) minutes" : String(format: "%.1f hours", m / 60) }
    private func big(_ n: String, _ l: String, _ o: Double) -> some View { VStack(alignment: .leading, spacing: 3) { Text(n).font(.system(size: 46, weight: .semibold)).tracking(-1.4).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6); Text(l).font(.system(size: 12)) }.foregroundStyle(Look.onBlack.opacity(o)) }
    private func line(_ a: String, _ b: String) -> some View { HStack { Text(a).foregroundStyle(Look.ink); Spacer(); Text(b).monospacedDigit().foregroundStyle(Look.ink) }.font(.system(size: 14)).padding(.horizontal, 16).padding(.vertical, 11) }
}
/// The last 26 weeks, one square a day, lighter for more words.
struct Days: View {
    let days: [String: Int]
    var body: some View {
        let cal = Calendar(identifier: .gregorian), today = Date(), wd = (cal.component(.weekday, from: today) + 5) % 7
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) { ForEach(0..<26, id: \.self) { w in VStack(spacing: 3) { ForEach(0..<7, id: \.self) { d in
                let back = (25 - w) * 7 + wd - d, date = cal.date(byAdding: .day, value: -back, to: today)!, n = days[Store.day(date)] ?? 0
                RoundedRectangle(cornerRadius: 2).fill(Look.onBlack.opacity(back < 0 ? 0 : n == 0 ? 0.09 : n < 250 ? 0.32 : n < 500 ? 0.52 : n < 750 ? 0.75 : 1)).frame(width: 14, height: 14)
                    .help(back < 0 ? "" : "\(date.formatted(date: .abbreviated, time: .omitted)): \(n.formatted()) words")
            } } } }
            Text("Last 26 weeks").font(.system(size: 12)).foregroundStyle(Look.onBlack.opacity(0.5))
        }.accessibilityElement().accessibilityLabel("Words on each of the last 182 days")
    }
}

/// Notes, both as a page and as the small floating window.
struct NotesView: View {
    @Bindable var model: Model
    var floating = false
    @State private var query = ""
    @State private var chosen: String?
    @State private var text = ""
    @State private var saver: Task<Void, Never>?
    @State private var busy = false
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) { Image(systemName: "magnifyingglass").foregroundStyle(Look.soft); TextField("Search", text: $query).textFieldStyle(.plain) }.font(.system(size: 13)).padding(.horizontal, 10).frame(height: 28).background(Look.ink.opacity(0.06), in: .capsule)
                    IconButton("square.and.pencil", "New note") { new() }.keyboardShortcut("n")
                }
                ScrollView { LazyVStack(alignment: .leading, spacing: 2) { ForEach(shown) { n in
                    Button { pick(n) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) { if n.pinned { Image(systemName: "pin.fill").font(.system(size: 9)) }; Text(n.title).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                            Text(n.edited.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Look.soft)
                        }.foregroundStyle(Look.ink).padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).background(chosen == n.id ? Look.ink.opacity(0.09) : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
                    }.buttonStyle(.plain)
                } } }
            }.padding(10).frame(width: floating ? 168 : 210)
            Rectangle().fill(Look.hair).frame(width: 0.5)
            if let n = model.notes.first(where: { $0.id == chosen }) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        Menu(busy ? "Working" : "Rewrite") { ForEach(model.transforms) { t in Button(t.name) { rewrite(t) } } }.menuStyle(.borderlessButton).fixedSize().disabled(busy || text.isEmpty)
                        Spacer()
                        IconButton(n.pinned ? "pin.slash" : "pin", n.pinned ? "Unpin" : "Pin") { flush(); var x = current(n); x.pinned.toggle(); try? model.store.save(x); model.refresh() }
                        IconButton("doc.on.doc", "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); model.notice = "Copied" }
                        IconButton("trash", "Delete") { saver?.cancel(); try? model.store.deleteNote(n.id); chosen = nil; model.refresh(); if let f = model.notes.first { pick(f) } }
                    }.font(.system(size: 13)).padding(.horizontal, 12).frame(height: 40)
                    TextEditor(text: $text).font(.system(size: 15)).lineSpacing(4).scrollContentBackground(.hidden).padding(.horizontal, 12).padding(.bottom, 12).focused($typing)
                        .overlay(alignment: .topLeading) { if text.isEmpty { Text("Type, or hold \(model.talkKey.short) and speak.").font(.system(size: 15)).foregroundStyle(Look.soft).padding(.leading, 17).allowsHitTesting(false) } }
                        .onChange(of: text) { saver?.cancel(); saver = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { flush() } } }
                }
            } else { VStack(spacing: 12) { Text("No note open").font(.system(size: 14)).foregroundStyle(Look.soft); Button("New note") { new() }.buttonStyle(InkButton()) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Look.plate)
        .onAppear { if chosen == nil, let f = model.notes.first { pick(f, focus: floating) } }
        .onDisappear { flush() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in flush() }
    }
    private var shown: [Note] { query.isEmpty ? model.notes : model.notes.filter { $0.body.localizedStandardContains(query) } }
    private func current(_ n: Note) -> Note { var x = model.notes.first { $0.id == n.id } ?? n; x.body = text; return x }
    private func pick(_ n: Note, focus: Bool = true) { flush(); chosen = n.id; text = n.body; if focus { typing = true } }
    private func new() { flush(); let n = Note(); try? model.store.save(n); query = ""; model.refresh(); chosen = n.id; text = ""; typing = true }
    private func flush() {
        saver?.cancel(); guard let id = chosen, var n = model.notes.first(where: { $0.id == id }), n.body != text else { return }
        n.body = text; n.edited = Date(); try? model.store.save(n); model.notes = (try? model.store.notes()) ?? model.notes
    }
    private func rewrite(_ t: Transform) { let id = chosen; busy = true; Task { let out = await model.run(t, on: text); busy = false; if let out, id == chosen { model.rewrite = .init(name: t.name, before: text, after: out); text = out; flush(); model.showChanges() } } }
}

struct MeetingsPage: View {
    @Bindable var model: Model
    @State private var open: String?
    private var m: MeetingRecorder { model.meetings }
    var body: some View {
        if let id = open, let x = m.list.first(where: { $0.id == id }) { MeetingView(model: model, meeting: x) { open = nil } } else {
            HStack(alignment: .top) {
                Heading("Meetings", "Writes down a call from your microphone and the Mac's own sound. Nothing joins the call and no sound is kept. Tell people before you start.")
                Spacer(minLength: 20)
                if m.now == nil { Button("Start") { Task { await m.start() } }.buttonStyle(InkButton()).disabled(!model.micAllowed || !model.modelReady) } else { Button("Finish") { Task { await m.stop() } }.buttonStyle(InkButton()) }
            }
            if let p = m.problem { Plate { HStack(spacing: 12) { TriangleSign().frame(width: 11, height: 10).foregroundStyle(Look.ink); Text(p).font(.system(size: 13)).foregroundStyle(Look.ink).fixedSize(horizontal: false, vertical: true) }.padding(16) } }
            if let now = m.now {
                VStack(alignment: .leading, spacing: 14) {
                    TimelineView(.periodic(from: now.began, by: 1)) { c in Text(clock(c.date.timeIntervalSince(now.began))).font(.system(size: 46, weight: .semibold)).tracking(-1.4).monospacedDigit() }
                    Text(now.lines.isEmpty ? "Listening. Lines appear after each pause. Headphones give the best result." : "Saved as you go").font(.system(size: 12)).opacity(0.6)
                }.foregroundStyle(Look.onBlack).padding(22).frame(maxWidth: .infinity, alignment: .leading).background(Look.black, in: .rect(cornerRadius: 16))
                if !now.lines.isEmpty { Plate { Lines(lines: Array(now.lines.suffix(30))) } }
            }
            if m.list.filter({ $0.id != m.now?.id }).isEmpty, m.now == nil { Text("No meetings yet.").font(.system(size: 14)).foregroundStyle(Look.soft) }
            else { Plate { ForEach(Array(m.list.filter { $0.id != m.now?.id }.enumerated()), id: \.element.id) { i, x in
                if i > 0 { Hair() }
                Button { open = x.id } label: { HStack { VStack(alignment: .leading, spacing: 2) { Text(x.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Look.ink); Text("\(clock(x.seconds)), \(x.lines.count) lines").font(.system(size: 12)).monospacedDigit().foregroundStyle(Look.soft) }; Spacer(); if m.summing == x.id { ProgressView().controlSize(.small) }; Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Look.soft) }.padding(.horizontal, 16).padding(.vertical, 11).contentShape(.rect) }.buttonStyle(.plain)
            } } }
        }
    }
}
struct TriangleSign: Shape { func path(in r: CGRect) -> Path { Path { p in p.move(to: .init(x: r.midX, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: r.maxY)); p.closeSubpath() } } }
func clock(_ s: Double) -> String { let n = max(0, Int(s)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }
struct Lines: View {
    let lines: [Meeting.Line]
    var body: some View { LazyVStack(alignment: .leading, spacing: 12) { ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(clock(l.at)).monospacedDigit().foregroundStyle(Look.soft).frame(width: 52, alignment: .leading)
            Text(l.me ? "Me" : "Others").foregroundStyle(Look.soft).frame(width: 48, alignment: .leading)
            Text(l.text).foregroundStyle(Look.ink).fontWeight(l.me ? .medium : .regular).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13))
    } }.padding(16) }
}
struct MeetingView: View {
    let model: Model, meeting: Meeting, back: () -> Void
    @State private var title = ""
    @State private var sure = false
    var body: some View {
        HStack { Button { back() } label: { Label("Meetings", systemImage: "chevron.left") }.buttonStyle(QuietButton()); Spacer()
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(meeting.title)\n\n\(meeting.summary.isEmpty ? "" : meeting.summary + "\n\n")\(meeting.transcript)", forType: .string); model.notice = "Copied" }.buttonStyle(QuietButton())
            Button("Delete") { sure = true }.buttonStyle(QuietButton()) }
            .confirmationDialog("Delete this meeting?", isPresented: $sure) { Button("Delete", role: .destructive) { model.meetings.delete(meeting); back() } } message: { Text("This cannot be undone.") }
        TextField("Title", text: $title).textFieldStyle(.plain).font(.system(size: 26, weight: .semibold)).foregroundStyle(Look.ink).onAppear { title = meeting.title }.onChange(of: title) { if !title.isEmpty, title != meeting.title { var m = meeting; m.title = title; model.meetings.save(m) } }
        if meeting.summary.isEmpty {
            if Writer.problem == nil { Button(model.meetings.summing == meeting.id ? "Writing the summary" : "Write a summary") { Task { await model.meetings.summarise(meeting) } }.buttonStyle(InkButton()).disabled(model.meetings.summing != nil) } else { NeedsWriter() }
        } else { Plate { Text(LocalizedStringKey(meeting.summary)).font(.system(size: 14)).lineSpacing(3).foregroundStyle(Look.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(16) } }
        Label2("Everything said"); Plate { Lines(lines: meeting.lines) }
    }
}

/// The old and new text of the last rewrite, side by side.
struct ChangesView: View {
    let model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let r = model.rewrite {
                Text(r.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(Look.ink)
                HStack(alignment: .top, spacing: 14) { side("Before", r.before); side("After", r.after) }
            } else { Text("No rewrite yet").foregroundStyle(Look.soft) }
        }.padding(22).padding(.top, 14).frame(minWidth: 560, minHeight: 320, alignment: .topLeading).background(Look.ground)
    }
    private func side(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(Look.soft); Spacer(); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }.buttonStyle(QuietButton()) }
            Plate { ScrollView { Text(s).font(.system(size: 14)).lineSpacing(3).foregroundStyle(Look.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14) } }
        }
    }
}

/// Plays one saved recording at a time.
@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    static let shared = Player()
    var playing: String?
    @ObservationIgnored private var p: AVAudioPlayer?
    func toggle(_ name: String) -> Bool {
        if playing == name { p?.stop(); playing = nil; return true }
        guard let x = try? AVAudioPlayer(contentsOf: SoundFile.url(name)) else { return false }
        p = x; x.delegate = self; x.play(); playing = name; return true
    }
    nonisolated func audioPlayerDidFinishPlaying(_ q: AVAudioPlayer, successfully f: Bool) { DispatchQueue.main.async { MainActor.assumeIsolated { self.playing = nil } } }
}

/// Click, then press the new keys. Esc leaves it as it was.
struct ShortcutBox: View {
    let model: Model, job: Job
    @State private var watch: Any?
    var body: some View {
        HStack(spacing: 6) {
            if model.shortcuts[job] != job.usual, watch == nil { Button("Reset") { set(job.usual) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Look.soft) }
            Button(watch == nil ? model.shortcuts[job]!.shown : "Press the keys") { watch == nil ? listen() : stop() }.buttonStyle(QuietButton())
        }.onDisappear { stop() }
    }
    private func listen() {
        model.keys.paused = true
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            guard let s = Shortcut(e) else { model.notice = "Use Control, Option or Command with another key"; return nil }
            if s.isTaken { model.notice = "\(s.shown) is already used for something else" } else { set(s); stop() }
            return nil
        }
    }
    private func set(_ s: Shortcut) { if model.shortcuts.contains(where: { $0.key != job && $0.value.code == s.code && $0.value.mods == s.mods }) { model.notice = "\(s.shown) is already used by Hark" } else { model.shortcuts[job] = s } }
    private func stop() { if let watch { NSEvent.removeMonitor(watch) }; watch = nil; model.keys.paused = false }
}
