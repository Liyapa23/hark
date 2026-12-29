import HarkCore
import SwiftUI

struct HistoryScreen: View {
    @Bindable var phone: Phone
    @State private var sure = false
    var body: some View {
        NavigationStack {
            Group {
                if phone.entries.isEmpty {
                    if phone.search.isEmpty { Empty(title: "Nothing yet", why: phone.keep == .never ? "You have asked Hark not to keep history. You can change that in Settings." : "Everything you dictate is kept here, on this iPhone only. Sound is never saved.") }
                    else { Empty(title: "No match", why: "Try fewer letters.") }
                } else {
                    ForEach(days, id: \.0) { day, list in
                        VStack(spacing: 10) { Caption(day); Plate { LazyVStack(spacing: 0) { ForEach(Array(list.enumerated()), id: \.element.id) { i, e in if i > 0 { Hair() }; EntryRow(phone: phone, e: e) } } } }
                    }
                }
            }
            .page().navigationTitle("History").searchable(text: $phone.search, prompt: "Search")
            .toolbar { if !phone.entries.isEmpty { ToolbarItem { Menu { Button("Delete all history", systemImage: "trash", role: .destructive) { sure = true } } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More") } } }
            .confirmationDialog("Delete all history?", isPresented: $sure, titleVisibility: .visible) { Button("Delete all", role: .destructive) { phone.removeAll() } } message: { Text("This cannot be undone. Your words, snippets and notes stay.") }
        }
    }
    private var days: [(String, [Entry])] {
        let c = Calendar.current
        return Dictionary(grouping: phone.entries) { c.startOfDay(for: $0.at) }.sorted { $0.key > $1.key }
            .map { (c.isDateInToday($0.key) ? "Today" : c.isDateInYesterday($0.key) ? "Yesterday" : $0.key.formatted(.dateTime.weekday(.wide).day().month(.wide)), $0.value) }
    }
}

struct EntryRow: View {
    let phone: Phone, e: Entry
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(e.text).font(.body).foregroundStyle(Look.ink).lineLimit(4).multilineTextAlignment(.leading)
                HStack(spacing: 8) { Text(e.at.formatted(date: .omitted, time: .shortened)); Text(e.app); if e.before != nil { Text("Rewritten") } }.font(.footnote).foregroundStyle(Look.soft)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16).padding(.trailing, 52).padding(.vertical, 13).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { Button { phone.copy(e.text) } label: { Image(systemName: "doc.on.doc").font(.subheadline).foregroundStyle(Look.soft).frame(width: 48, height: 48).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Copy") }
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { phone.copy(e.text) }; Button("Delete", systemImage: "trash", role: .destructive) { phone.remove(e) } }
        .sheet(isPresented: $open) { EntrySheet(phone: phone, first: e).preferredColorScheme(phone.theme.scheme) }
    }
}

/// One dictation: read it, fix it, reword it, or throw it away.
struct EntrySheet: View {
    @Bindable var phone: Phone
    let first: Entry
    @State private var draft: String?
    @State private var lessons: [Learn.Lesson] = []
    @State private var working: String?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var close
    private var e: Entry { phone.entries.first { $0.id == first.id } ?? first }
    var body: some View {
        NavigationStack {
            Group {
                if draft != nil {
                    Plate { TextEditor(text: .init(get: { draft ?? "" }, set: { draft = $0 })).font(.body).focused($typing).scrollContentBackground(.hidden).frame(minHeight: 180).padding(12) }
                    Text("Put right any word it got wrong. Hark then offers to remember it.").font(.subheadline).foregroundStyle(Look.soft).padding(.horizontal, 4)
                } else {
                    Plate { Text(e.text).font(.body).foregroundStyle(Look.ink).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(16) }
                    ForEach(lessons, id: \.self) { lesson($0) }
                    HStack(spacing: 10) {
                        Button("Copy") { phone.copy(e.text) }.buttonStyle(InkButton(wide: true))
                        Button { draft = e.text; lessons = []; typing = true } label: { Text("Fix a mistake").frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(QuietButton())
                    }
                    rewording
                    if !e.raw.isEmpty, e.raw != e.text { VStack(spacing: 10) { Caption("What was heard"); Plate { Text(e.raw).font(.system(.body, design: .serif).italic()).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true).padding(16) } } }
                    Button(role: .destructive) { phone.remove(e); close() } label: { Text("Delete").frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(QuietButton())
                }
            }
            .page().navigationTitle(e.at.formatted(date: .abbreviated, time: .shortened)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let t = draft {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { draft = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { lessons = phone.correct(e, to: t.trimmingCharacters(in: .whitespacesAndNewlines)); draft = nil }.disabled(t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                } else { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            }
        }
        // The sheet covers the main screen, so messages are shown here too.
        .overlay(alignment: .top) { Notice(phone: phone) }
    }
    @ViewBuilder private var rewording: some View {
        VStack(spacing: 10) {
            Caption("Reword")
            Plate {
                if e.before != nil { Button { phone.swap(e) } label: { line("Swap back to the earlier wording", "arrow.uturn.backward") }.buttonStyle(.plain); Hair() }
                if let p = Phone.writerProblem { Text(p).font(.subheadline).foregroundStyle(Look.soft).padding(16) }
                else { ForEach(Array(phone.transforms.enumerated()), id: \.element.id) { i, t in
                    if i > 0 { Hair() }
                    Button { go(t) } label: { line(t.name, working == t.id ? "ellipsis" : "sparkle") }.buttonStyle(.plain).disabled(working != nil)
                } }
            }
        }
    }
    private func line(_ t: String, _ i: String) -> some View { HStack { Text(t).foregroundStyle(Look.ink); Spacer(); Image(systemName: i).foregroundStyle(Look.soft) }.font(.body).padding(.horizontal, 16).frame(minHeight: 50).contentShape(.rect) }
    private func go(_ t: HarkCore.Transform) {
        working = t.id; let from = e
        Task { defer { working = nil }
            do { let s = try await Writer.run(t, on: from.text); guard !s.isEmpty, s != from.text else { phone.notice = "It already reads well, so nothing changed"; return }; phone.rewrite(from, to: s) } catch { phone.notice = Phone.rewordingFailed(error) } }
    }
    private func lesson(_ l: Learn.Lesson) -> some View {
        Plate {
            VStack(alignment: .leading, spacing: 10) {
                Text("Always write \(Text(l.write).bold()) when it hears “\(l.heard)”?").font(.body).foregroundStyle(Look.ink)
                if phone.isRisky(l.heard) { Text("“\(l.heard)” is ordinary English, so this would change it in normal sentences too.").font(.subheadline).foregroundStyle(Look.soft) }
                HStack { Button("Always") { phone.teach(l.write, heard: [l.heard]); lessons.removeAll { $0 == l } }.buttonStyle(InkButton()); Button("Just this once") { lessons.removeAll { $0 == l } }.buttonStyle(QuietButton()) }
            }.fixedSize(horizontal: false, vertical: true).padding(16)
        }
    }
}
