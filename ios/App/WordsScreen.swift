import HarkCore
import SwiftUI

struct WordsScreen: View {
    @Bindable var phone: Phone
    @State private var side = 0
    @State private var word: Term?
    @State private var snippet: Snippet?
    var body: some View {
        NavigationStack {
            Group {
                Picker("Show", selection: $side) { Text("Dictionary").tag(0); Text("Snippets").tag(1) }.pickerStyle(.segmented)
                if side == 0 {
                    if phone.terms.isEmpty { Empty(title: "Teach it a word", why: "Names, brands and places. Say how it should be written, and what Hark hears instead.") }
                    else { Plate { ForEach(Array(phone.terms.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Hair() }
                        row(t.write, t.heard.isEmpty ? "Spelling and capitals" : "Heard as \(t.heard.joined(separator: ", "))") { word = t } delete: { try? phone.store.deleteTerm(t.id); phone.refresh() }
                    } } }
                } else {
                    if phone.snippets.isEmpty { Empty(title: "Say a little, write a lot", why: "Say a short phrase, such as “my address”, and Hark writes the whole thing.") }
                    else { Plate { ForEach(Array(phone.snippets.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Hair() }
                        row(s.trigger, s.text) { snippet = s } delete: { try? phone.store.deleteSnippet(s.id); phone.refresh() }
                    } } }
                }
            }
            .page().navigationTitle("Words")
            .toolbar { ToolbarItem { Button { if side == 0 { word = Term(write: "") } else { snippet = Snippet(trigger: "", text: "") } } label: { Image(systemName: "plus") }.accessibilityLabel(side == 0 ? "Add a word" : "Add a snippet") } }
            .sheet(item: $word) { WordSheet(phone: phone, t: $0).presentationDetents([.medium, .large]).preferredColorScheme(phone.theme.scheme) }
            .sheet(item: $snippet) { SnippetSheet(phone: phone, s: $0).presentationDetents([.medium, .large]).preferredColorScheme(phone.theme.scheme) }
        }
    }
    private func row(_ a: String, _ b: String, _ go: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack { VStack(alignment: .leading, spacing: 3) { Text(a).font(.body.weight(.semibold)).foregroundStyle(Look.ink); Text(b).font(.subheadline).foregroundStyle(Look.soft).lineLimit(2).multilineTextAlignment(.leading) }; Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.soft.opacity(0.6)) }
                .padding(.horizontal, 16).padding(.vertical, 12).contentShape(.rect)
        }.buttonStyle(.plain).contextMenu { Button("Delete", systemImage: "trash", role: .destructive, action: delete) }
    }
}

struct Field: View {
    let label: String, hint: String
    @Binding var text: String
    var lines = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(Look.soft)
            TextField(hint, text: $text, axis: .vertical).lineLimit(lines...max(lines, 8)).font(.body).textInputAutocapitalization(.never).autocorrectionDisabled()
        }.padding(16)
    }
}

struct WordSheet: View {
    @Bindable var phone: Phone
    let t: Term
    @State private var write = ""
    @State private var heard = ""
    @Environment(\.dismiss) private var close
    private var parts: [String] { heard.split(whereSeparator: { ",\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    var body: some View {
        NavigationStack {
            Group {
                Plate { Field(label: "Write it like this", hint: "Brightwell", text: $write); Hair(); Field(label: "When it hears (optional, commas between)", hint: "bright well, brite well", text: $heard) }
                if let r = parts.first(where: { phone.isRisky($0) }) { Text("“\(r)” is ordinary English, so it would change in normal sentences too.").font(.subheadline).foregroundStyle(Look.soft).padding(.horizontal, 4) }
                if t.id != 0 { Button(role: .destructive) { try? phone.store.deleteTerm(t.id); phone.refresh(); close() } label: { Text("Delete").frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(QuietButton()) }
            }
            .page().navigationTitle(t.id == 0 ? "New word" : "Edit word").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(write.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .onAppear { write = t.write; heard = t.heard.joined(separator: ", ") }
        }
    }
    private func save() {
        let w = write.trimmingCharacters(in: .whitespacesAndNewlines)
        do { if t.id == 0 { try phone.store.teach(w, heard: parts) } else { try phone.store.save(Term(id: t.id, write: w, heard: parts)) }; phone.refresh(); close() }
        catch { phone.notice = "That word is already in the list" }
    }
}

struct SnippetSheet: View {
    @Bindable var phone: Phone
    let s: Snippet
    @State private var trigger = ""
    @State private var text = ""
    @Environment(\.dismiss) private var close
    var body: some View {
        NavigationStack {
            Group {
                Plate { Field(label: "When you say", hint: "my address", text: $trigger); Hair(); Field(label: "Hark writes", hint: "The whole text", text: $text, lines: 4) }
                if s.id != 0 { Button(role: .destructive) { try? phone.store.deleteSnippet(s.id); phone.refresh(); close() } label: { Text("Delete").frame(maxWidth: .infinity, minHeight: 50) }.buttonStyle(QuietButton()) }
            }
            .page().navigationTitle(s.id == 0 ? "New snippet" : "Edit snippet").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    do { try phone.store.save(Snippet(id: s.id, trigger: trigger, text: text)); phone.refresh(); close() }
                    catch let e as Store.Failure where !e.message.contains("UNIQUE") { phone.notice = e.message } catch { phone.notice = "Another snippet already uses that phrase" }
                }.disabled(trigger.trimmingCharacters(in: .whitespaces).isEmpty || text.isEmpty) }
            }
            .onAppear { trigger = s.trigger; text = s.text }
        }
    }
}
