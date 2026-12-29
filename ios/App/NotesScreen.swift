import HarkCore
import SwiftUI

struct NotesScreen: View {
    @Bindable var phone: Phone
    @State private var q = ""
    @State private var path: [String] = []
    private var list: [Note] { q.isEmpty ? phone.notes : phone.notes.filter { $0.body.localizedStandardContains(q) } }
    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if list.isEmpty { q.isEmpty ? Empty(title: "No notes yet", why: "Tap the pencil, then speak or type. Notes stay on this iPhone unless you send them to your Mac.") : Empty(title: "No match", why: "Try fewer letters.") }
                let pinned = list.filter(\.pinned), rest = list.filter { !$0.pinned }
                if !pinned.isEmpty { group("Pinned", pinned) }
                if !rest.isEmpty { group(pinned.isEmpty ? nil : "Everything else", rest) }
            }
            .page().navigationTitle("Notes").searchable(text: $q, prompt: "Search")
            .toolbar { ToolbarItem { Button { path = [UUID().uuidString] } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("New note") } }
            .navigationDestination(for: String.self) { id in NoteEditor(phone: phone, note: phone.notes.first { $0.id == id } ?? Note(id: id)) }
        }
    }
    private func group(_ t: String?, _ l: [Note]) -> some View {
        VStack(spacing: 10) {
            if let t { Caption(t) }
            Plate { ForEach(Array(l.enumerated()), id: \.element.id) { i, n in
                if i > 0 { Hair() }
                NavigationLink(value: n.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(n.title).font(.body.weight(.semibold)).foregroundStyle(Look.ink).lineLimit(1)
                        Text(second(n)).font(.subheadline).foregroundStyle(Look.soft).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 13).contentShape(.rect)
                }.buttonStyle(.plain)
                .contextMenu {
                    Button(n.pinned ? "Unpin" : "Pin", systemImage: n.pinned ? "pin.slash" : "pin") { var x = n; x.pinned.toggle(); x.edited = .now; try? phone.store.save(x); phone.refresh() }
                    Button("Copy", systemImage: "doc.on.doc") { phone.copy(n.body) }
                    Button("Delete", systemImage: "trash", role: .destructive) { try? phone.store.deleteNote(n.id); phone.refresh() }
                }
            } }
        }
    }
    private func second(_ n: Note) -> String {
        let when = Calendar.current.isDateInToday(n.edited) ? n.edited.formatted(date: .omitted, time: .shortened) : n.edited.formatted(.dateTime.day().month(.abbreviated))
        let rest = n.body.split(separator: "\n").dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? when : "\(when)  \(rest)"
    }
}

struct NoteEditor: View {
    @Bindable var phone: Phone
    @State var note: Note
    @State private var at: TextSelection?
    @State private var saving: Task<Void, Never>?
    @State private var before: String?
    @State private var working = false
    @State private var sure = false
    @State private var gone = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var close
    private var on: Bool { phone.phase == .listening && phone.source == .note }
    var body: some View {
        TextEditor(text: $note.body, selection: $at).font(.body).lineSpacing(4).focused($typing).scrollContentBackground(.hidden)
            .padding(.horizontal, 12).frame(maxWidth: 680).frame(maxWidth: .infinity).background(Look.plate)
            .overlay(alignment: .topLeading) { if note.body.isEmpty { Text("Speak or type").font(.body).foregroundStyle(Look.soft).padding(.leading, 17).padding(.top, 8).allowsHitTesting(false) } }
            .navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarVisibility(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItemGroup {
                    Button { note.pinned.toggle(); touch() } label: { Image(systemName: note.pinned ? "pin.fill" : "pin") }.accessibilityLabel(note.pinned ? "Unpin" : "Pin")
                    Menu {
                        if let b = before { Button("Undo the rewording", systemImage: "arrow.uturn.backward") { note.body = b; before = nil; at = nil } }
                        Section(Phone.writerProblem ?? "Reword") { if Phone.writerProblem == nil { ForEach(phone.transforms) { t in Button(t.name) { reword(t) } } } }
                        Section { Button("Copy", systemImage: "doc.on.doc") { phone.copy(note.body) }; ShareLink(item: note.body); Button("Delete", systemImage: "trash", role: .destructive) { sure = true } }
                    } label: { Image(systemName: working ? "hourglass" : "ellipsis") }.accessibilityLabel("More")
                }
            }
            .safeAreaInset(edge: .bottom) { bar }
            .confirmationDialog("Delete this note?", isPresented: $sure, titleVisibility: .visible) { Button("Delete", role: .destructive) { gone = true; try? phone.store.deleteNote(note.id); phone.refresh(); close() } }
            .onChange(of: note.body) { touch() }
            .onAppear { phone.intoNote = put; if note.body.isEmpty { typing = true } }
            .onDisappear { if on { phone.finish() } else { phone.intoNote = nil }; save() }
    }
    private var bar: some View {
        HStack(spacing: 12) {
            if on {
                Button { phone.cancel() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 50, height: 50) }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Cancel")
                HStack(spacing: 10) { Bars(level: phone.level, height: 20); Text(phone.words.isEmpty ? "Listening" : phone.words).font(.system(.subheadline, design: .serif).italic()).lineLimit(1).truncationMode(.head) }
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).glassEffect(.regular, in: .capsule)
            } else { Spacer() }
            Button { phone.tapFelt(); phone.talk(.note) } label: {
                Group { if phone.phase == .working { ProgressView().tint(Look.plate) } else if on { Image(systemName: "checkmark").font(.title3.weight(.semibold)) } else { HStack(spacing: 10) { Bars(level: 1, height: 20, still: true); Text("Speak").font(.body.weight(.semibold)) } } }
                    .foregroundStyle(Look.plate).padding(.horizontal, on ? 0 : 20).frame(minWidth: 50, minHeight: 50).background(Look.ink, in: .capsule)
            }.buttonStyle(TalkPlate.Press()).disabled(phone.phase == .working || !phone.modelReady).accessibilityLabel(on ? "Finish" : "Speak")
        }.padding(.horizontal, 16).padding(.bottom, 8).animation(.snappy(duration: 0.2), value: on)
    }
    /// Puts dictated text where the cursor is.
    private func put(_ s: String) {
        var i = note.body.endIndex, j = i
        if case .selection(let r) = at?.indices, r.lowerBound <= note.body.endIndex, r.upperBound <= note.body.endIndex { i = r.lowerBound; j = r.upperBound }
        let head = String(note.body[..<i]), tail = String(note.body[j...])
        let new = head + Cleaner.fit(s, after: head.isEmpty ? nil : head)
        note.body = new + tail
        at = TextSelection(insertionPoint: note.body.index(note.body.startIndex, offsetBy: new.count))
        if gone || !typing { save() }
    }
    private func touch() {
        note.edited = .now; saving?.cancel()
        saving = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { save() } }
    }
    private func save() {
        saving?.cancel(); guard !gone else { return }
        if note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try? phone.store.deleteNote(note.id) }
        else if phone.notes.first(where: { $0.id == note.id }) != note { try? phone.store.save(note) } else { return }
        phone.refresh()
    }
    private func reword(_ t: HarkCore.Transform) {
        working = true; let from = note.body
        Task { defer { working = false }
            do { let s = try await Writer.run(t, on: from); if s.isEmpty || s == from { phone.notice = "It already reads well, so nothing changed" } else if note.body == from { before = from; at = nil; note.body = s } } catch { phone.notice = Phone.rewordingFailed(error) } }
    }
}
