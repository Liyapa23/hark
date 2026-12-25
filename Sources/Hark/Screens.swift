import AppKit
import HarkCore
import SwiftUI

enum Page: String, CaseIterable, Identifiable { case home = "Home", history = "History", dictionary = "Dictionary", settings = "Settings"
    var id: String { rawValue }
    var icon: String { switch self { case .home: "waveform"; case .history: "clock"; case .dictionary: "character.book.closed"; case .settings: "slider.horizontal.3" } } }

struct MainView: View {
    @Bindable var model: Model
    @State var page: Page = .home
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Look.ink).padding(.horizontal, 12).padding(.bottom, 14)
                ForEach(Page.allCases) { p in
                    Button { page = p } label: {
                        HStack(spacing: 10) { Image(systemName: p.icon).frame(width: 18); Text(p.rawValue); Spacer(minLength: 0) }
                            .font(.system(size: 13, weight: page == p ? .semibold : .regular)).foregroundStyle(Look.ink)
                            .padding(.horizontal, 12).frame(height: 34).background(page == p ? Look.ink.opacity(0.09) : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityAddTraits(page == p ? .isSelected : [])
                }
                Spacer()
                HStack(spacing: 7) {
                    (model.ready ? AnyView(Circle().frame(width: 7, height: 7)) : AnyView(Rectangle().frame(width: 7, height: 7)))
                    Text(model.ready ? "Ready" : "Needs you").font(.system(size: 12))
                }.foregroundStyle(Look.soft).padding(.horizontal, 12)
            }
            .padding(.top, 44).padding(.bottom, 16).padding(.horizontal, 8).frame(width: 178)
            .glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(8)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch page {
                    case .home: HomePage(model: model)
                    case .history: HistoryPage(model: model)
                    case .dictionary: DictionaryPage(model: model)
                    case .settings: SettingsPage(model: model)
                    }
                }.frame(maxWidth: 680, alignment: .leading).padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 32).frame(maxWidth: .infinity)
            }.scrollIndicators(.automatic)
        }
        .background(Look.ground).tint(Look.ink).ignoresSafeArea()
        .overlay(alignment: .bottom) {
            if let n = model.notice {
                Text(n).font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(minHeight: 36).glassEffect(.regular, in: .capsule).padding(.bottom, 18)
                    .task(id: n) { try? await Task.sleep(for: .seconds(4)); model.notice = nil }
            }
        }
        .frame(minWidth: 760, minHeight: 540)
    }
}

struct HomePage: View {
    @Bindable var model: Model
    @State private var scratch = ""
    var body: some View {
        if !model.ready { SetupPlate(model: model) }
        VStack(alignment: .leading, spacing: 26) {
            HStack { Text("Hold \(model.talkKey.short) and speak"); Spacer(); Text("Let go to paste") }.font(.system(size: 13, weight: .medium)).foregroundStyle(Look.onBlack.opacity(0.75))
            HStack(alignment: .bottom, spacing: 40) {
                figure(model.stats.typicalWaitMs > 0 ? String(format: "%.2f", Double(model.stats.typicalWaitMs) / 1000) : "–", "seconds, typical wait", 1)
                figure(model.stats.wordsThisWeek.formatted(), "words in 7 days", 0.62)
                figure(model.stats.words.formatted(), "words in total", 0.38)
            }
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).background(Look.black, in: .rect(cornerRadius: 16))

        VStack(alignment: .leading, spacing: 10) {
            Label2("Try it here")
            Plate { TextEditor(text: $scratch).font(.system(size: 15)).scrollContentBackground(.hidden).padding(10).frame(height: 92)
                .overlay(alignment: .topLeading) { if scratch.isEmpty { Text("Click here, hold \(model.talkKey.short), and say something.").font(.system(size: 15)).foregroundStyle(Look.soft).padding(.leading, 15).padding(.top, 10).allowsHitTesting(false) } } }
        }
        VStack(alignment: .leading, spacing: 10) {
            Label2("Keys")
            VStack(alignment: .leading, spacing: 7) {
                key("Keep listening without holding", "Double-tap \(model.talkKey.short), or press Space while holding")
                key("Cancel", "Esc")
                key("Paste, or copy, the last one again", "⌃⌘V, ⌃⌘C")
                key("Tidy up what I said", "Tap Shift while holding")
            }
        }
        if !model.entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) { Label2("Latest"); Plate { ForEach(Array(model.entries.prefix(3).enumerated()), id: \.element.id) { i, e in if i > 0 { Hair() }; EntryRow(model: model, e: e) } } }
        }
    }
    private func figure(_ n: String, _ l: String, _ o: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(n).font(.system(size: 46, weight: .semibold)).tracking(-1.4).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6); Text(l).font(.system(size: 12)) }.foregroundStyle(Look.onBlack.opacity(o))
    }
    private func key(_ what: String, _ how: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(what).foregroundStyle(Look.ink); Spacer(); Text(how).foregroundStyle(Look.soft) }.font(.system(size: 13))
    }
}

struct SetupPlate: View {
    @Bindable var model: Model
    var body: some View {
        Plate {
            Text("Two permissions and it works").font(.system(size: 17, weight: .semibold)).padding(16)
            Hair(); row(model.micAllowed, "Microphone", "Only open while you hold the key.", "Allow") {
                if AVAuth.asked { open("Privacy_Microphone") } else { Task { _ = await AVAuth.ask(); model.checkPermissions() } }
            }
            Hair(); row(model.keysAllowed, "Accessibility", "Lets Hark notice the talk key and paste for you. Turn on Hark in the list.", "Open Settings") {
                AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary); open("Privacy_Accessibility")
            }
            if !model.modelReady { Hair(); row(false, "Speech model", model.modelProblem ?? "Loading", model.installing ? "Downloading" : "Get it from Apple") { Task { await model.installModel() } } }
        }
    }
    private func row(_ done: Bool, _ t: String, _ why: String, _ button: String, _ go: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            (done ? AnyView(Circle().frame(width: 9, height: 9)) : AnyView(Rectangle().frame(width: 9, height: 9))).foregroundStyle(done ? Look.soft : Look.ink)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.system(size: 14, weight: .medium)); Text(why).font(.system(size: 12)).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true) }
            Spacer()
            if done { Text("On").font(.system(size: 13)).foregroundStyle(Look.soft) } else { Button(button, action: go).buttonStyle(InkButton()) }
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }
    private func open(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!) }
}

struct EntryRow: View {
    let model: Model, e: Entry
    @State private var editing = false
    @State private var draft = ""
    @State private var lessons: [Learn.Lesson] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(e.at.formatted(date: Calendar.current.isDateInToday(e.at) ? .omitted : .abbreviated, time: .shortened)); if !e.app.isEmpty { Text(e.app) }
                if e.waitMs > 0 { Text(String(format: "%.2f s", Double(e.waitMs) / 1000)).monospacedDigit() }
                Spacer()
                if editing { Button("Save") { save() }.buttonStyle(InkButton()); Button("Cancel") { editing = false }.buttonStyle(QuietButton()) }
                else {
                    icon("doc.on.doc", "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.text, forType: .string); model.notice = "Copied" }
                    icon("pencil", "Fix a mistake") { draft = e.text; lessons = []; editing = true }
                    icon("trash", "Delete") { try? model.store.delete(e.id); model.refresh() }
                }
            }.font(.system(size: 11.5)).foregroundStyle(Look.soft)
            if editing { TextEditor(text: $draft).font(.system(size: 14)).scrollContentBackground(.hidden).frame(minHeight: 60).padding(6).background(Look.ground, in: .rect(cornerRadius: 8)) }
            else { Text(e.text).font(.system(size: 14)).foregroundStyle(Look.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            ForEach(lessons, id: \.self) { l in
                VStack(alignment: .leading, spacing: 6) {
                    Text("Always write \(Text(l.write).bold()) when it hears “\(l.heard)”?").font(.system(size: 13))
                    if model.isRisky(l.heard) { Text("“\(l.heard)” is ordinary English, so this would change it in normal sentences too.").font(.system(size: 12)).foregroundStyle(Look.soft) }
                    HStack { Button("Always") { model.teach(l.write, heard: [l.heard]); lessons.removeAll { $0 == l } }.buttonStyle(InkButton()); Button("Just this once") { lessons.removeAll { $0 == l } }.buttonStyle(QuietButton()) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Look.ground, in: .rect(cornerRadius: 10))
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }
    private func save() { lessons = model.correct(e, to: draft.trimmingCharacters(in: .whitespacesAndNewlines)); editing = false }
    private func icon(_ n: String, _ help: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: n).frame(width: 24, height: 22).contentShape(.rect) }.buttonStyle(.plain).help(help).accessibilityLabel(help) }
}

struct HistoryPage: View {
    @Bindable var model: Model
    @State private var sure = false
    var body: some View {
        HStack(alignment: .top) {
            Heading("History", "Saved on this Mac only. Sound is never saved.")
            Spacer()
            if !model.entries.isEmpty || !model.search.isEmpty { Button("Delete all") { sure = true }.buttonStyle(QuietButton()) }
        }.confirmationDialog("Delete all history?", isPresented: $sure) { Button("Delete all", role: .destructive) { try? model.store.deleteHistory(); model.refresh() } } message: { Text("This cannot be undone. Your dictionary stays.") }
        HStack(spacing: 8) { Image(systemName: "magnifyingglass").foregroundStyle(Look.soft); TextField("Search", text: $model.search).textFieldStyle(.plain) }.font(.system(size: 14)).padding(.horizontal, 14).frame(height: 36).glassEffect(.regular, in: .capsule)
        if model.entries.isEmpty { Text(model.search.isEmpty ? "Nothing yet. Hold \(model.talkKey.short) in any app and speak." : "No match.").font(.system(size: 14)).foregroundStyle(Look.soft) }
        else { Plate { LazyVStack(spacing: 0) { ForEach(Array(model.entries.enumerated()), id: \.element.id) { i, e in if i > 0 { Hair() }; EntryRow(model: model, e: e) } } } }
    }
}

struct DictionaryPage: View {
    @Bindable var model: Model
    @State private var write = ""
    @State private var heard = ""
    var body: some View {
        HStack(alignment: .top) {
            Heading("Dictionary", "Names, brands and shortcuts. Add how it should be written and what it gets heard as.")
            Spacer()
            if model.flowFound { Button("Copy words from Wispr Flow") { model.importFlow() }.buttonStyle(QuietButton()) }
        }
        Plate {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    field("Write", "Beehiiv", $write)
                    field("When it hears (optional, commas between)", "bee hive, be hive", $heard)
                    Button("Add") { model.teach(write, heard: parts(heard)); write = ""; heard = "" }.buttonStyle(InkButton()).disabled(write.trimmingCharacters(in: .whitespaces).isEmpty).padding(.top, 18)
                }
                if let r = parts(heard).first(where: { model.isRisky($0) }) { Text("“\(r)” is ordinary English, so it would change in normal sentences too.").font(.system(size: 12)).foregroundStyle(Look.soft) }
            }.padding(16)
        }
        if model.terms.isEmpty { Text("Empty. A shortcut works too: write your booking link when it hears “my booking link”.").font(.system(size: 14)).foregroundStyle(Look.soft) }
        else { Plate { ForEach(Array(model.terms.enumerated()), id: \.element.id) { i, t in if i > 0 { Hair() }; TermRow(model: model, t: t) } } }
    }
    private func parts(_ s: String) -> [String] { s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private func field(_ l: String, _ p: String, _ b: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(l).font(.system(size: 11.5)).foregroundStyle(Look.soft); TextField(p, text: b).textFieldStyle(.plain).font(.system(size: 14)).padding(.horizontal, 10).frame(height: 30).background(Look.ground, in: .rect(cornerRadius: 8)) }
    }
}
struct TermRow: View {
    let model: Model, t: Term
    @State private var editing = false
    @State private var write = ""
    @State private var heard = ""
    var body: some View {
        HStack(spacing: 12) {
            if editing {
                TextField("Write", text: $write).textFieldStyle(.roundedBorder); TextField("When it hears", text: $heard).textFieldStyle(.roundedBorder)
                Button("Save") {
                    let h = heard.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    do { try model.store.save(Term(id: t.id, write: write, heard: h)); editing = false } catch { model.notice = "That word is already in the list" }
                    model.refresh()
                }.buttonStyle(InkButton()).disabled(write.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                Text(t.write).font(.system(size: 14, weight: .medium)).lineLimit(2)
                Spacer()
                if !t.heard.isEmpty { Text(t.heard.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Look.soft).lineLimit(1) }
                Button { write = t.write; heard = t.heard.joined(separator: ", "); editing = true } label: { Image(systemName: "pencil").frame(width: 24, height: 22).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Look.soft).accessibilityLabel("Edit")
                Button { try? model.store.deleteTerm(t.id); model.refresh() } label: { Image(systemName: "trash").frame(width: 24, height: 22).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Look.soft).accessibilityLabel("Delete")
            }
        }.padding(.horizontal, 16).padding(.vertical, 9)
    }
}

struct SettingsPage: View {
    @Bindable var model: Model
    var body: some View {
        Heading("Settings")
        Plate {
            row("Talk key", model.talkKey == .fn ? "If the emoji window ever opens, go to System Settings, Keyboard, and set “Press 🌐 key to” to “Do Nothing”." : nil) { Picker("", selection: $model.talkKey) { ForEach(TalkKey.allCases) { Text($0.name).tag($0) } }.labelsHidden().fixedSize() }
            if model.flowRunning { Hair(); row("Wispr Flow is open", "Give the two apps different keys, or quit Flow, so they do not both answer.") { EmptyView() } }
            Hair(); row("Microphone", "The built-in one starts faster than AirPods.") { Picker("", selection: $model.micUID) { Text("Same as the Mac").tag(""); ForEach(Mic.devices()) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize() }
            Hair(); row("Start when I log in", nil) { sw($model.startsAtLogin) }
        }
        Plate {
            row("Show words as I speak", nil) { sw($model.liveWords) }
            Hair(); row("Take out ums and repeats", nil) { sw($model.removeFillers) }
            Hair(); row("Spoken commands", "“New line”, “new paragraph” and “scratch that”.") { sw($model.spokenCommands) }
            Hair(); row("Sounds when it starts and stops", nil) { sw($model.sounds) }
        }
        Plate {
            row("Keep history", nil) { Picker("", selection: $model.keep) { ForEach(Model.Keep.allCases) { Text($0.name).tag($0) } }.labelsHidden().fixedSize() }
            Hair(); row("Tidy up what I said", Tidy.problem ?? "Ready. Tap Shift while holding the key.") { EmptyView() }
            Hair(); row("Language", "British English only. Nothing is sent anywhere.") { EmptyView() }
        }
    }
    private func sw(_ b: Binding<Bool>) -> some View { Toggle("", isOn: b).labelsHidden().toggleStyle(.switch) }
    private func row<C: View>(_ t: String, _ why: String?, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.system(size: 14)).foregroundStyle(Look.ink); if let why { Text(why).font(.system(size: 12)).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true) } }
            Spacer(minLength: 16); c()
        }.padding(.horizontal, 16).padding(.vertical, 12).accessibilityElement(children: .combine)
    }
}
