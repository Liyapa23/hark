import HarkCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct HarkApp: App {
    @State private var phone = Phone.shared
    var body: some Scene {
        WindowGroup { Root(phone: phone).preferredColorScheme(phone.theme.scheme) }
    }
}

extension UTType { static let hark = UTType(exportedAs: "local.hark.file") }

struct Root: View {
    enum Tab: String { case home, history, notes, words, settings }
    @Bindable var phone: Phone
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .home
    @State private var incoming: Incoming?
    @Environment(\.scenePhase) private var scene

    struct Incoming: Identifiable { let id = UUID(); let data: Data; let words: Int, snippets: Int, notes: Int }

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Home", systemImage: "waveform", value: Tab.home) { HomeScreen(phone: phone, tab: $tab) }
            SwiftUI.Tab("History", systemImage: "clock", value: Tab.history) { HistoryScreen(phone: phone) }
            SwiftUI.Tab("Notes", systemImage: "square.and.pencil", value: Tab.notes) { NotesScreen(phone: phone) }
            SwiftUI.Tab("Words", systemImage: "character.book.closed", value: Tab.words) { WordsScreen(phone: phone) }
            SwiftUI.Tab("Settings", systemImage: "slider.horizontal.3", value: Tab.settings) { SettingsScreen(phone: phone, bring: look) }
        }
        .tint(Look.ink)
        .overlay(alignment: .top) { Notice(phone: phone) }
        .fullScreenCover(isPresented: $phone.showReturn) { ReturnScreen(phone: phone).preferredColorScheme(phone.theme.scheme) }
        .onOpenURL(perform: open)
        .onChange(of: scene) { _, s in
            if s == .active { phone.check(); if !phone.modelReady, !phone.installing { phone.loadModel() } }
            // The owner has gone back to the other app, so the way back is no longer needed.
            if s == .background { phone.showReturn = false }
        }
        .alert("Add these to Hark?", isPresented: .init(get: { incoming != nil }, set: { if !$0 { incoming = nil } }), presenting: incoming) { i in
            Button("Add") { phone.bring(i.data) }
            Button("Cancel", role: .cancel) {}
        } message: { i in
            Text("\(count(i.words, "word")), \(count(i.snippets, "snippet")) and \(count(i.notes, "note")). Nothing you have is removed. A snippet with the same phrase takes the new text.")
        }
    }

    private func open(_ u: URL) {
        if u.isFileURL { look(u); return }
        // Only a fresh request left by the keyboard starts the microphone. A link from anywhere else just opens the app.
        if u.host() == "listen" { phone.answerAsks(opened: true) }
        if u.host() == "setup" { tab = .home }
    }
    /// Reads a file someone sent and asks before adding anything.
    private func look(_ u: URL) {
        let opened = u.startAccessingSecurityScopedResource(); defer { if opened { u.stopAccessingSecurityScopedResource() } }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: u), let f = try? d.decode(HarkFile.self, from: data) else { phone.notice = "That is not a Hark file"; return }
        incoming = .init(data: data, words: f.words.count, snippets: f.snippets.count, notes: f.notes.count)
        if u.path().contains("/Inbox/") { try? FileManager.default.removeItem(at: u) }
    }
}
