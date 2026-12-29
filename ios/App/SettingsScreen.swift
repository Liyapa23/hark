import HarkCore
import SwiftUI

struct SettingsScreen: View {
    @Bindable var phone: Phone
    let bring: (URL) -> Void
    @State private var picking = false
    @State private var out: Out?
    struct Out: Identifiable { let id = UUID(); let url: URL }
    var body: some View {
        NavigationStack {
            Group {
                part("How it sounds") {
                    choose("Style", phone.style.name, Style.allCases, \.name, \.about, $phone.style) { $0.example }
                    Hair()
                    choose("Tidying", phone.cleanup.name, Cleanup.allCases, \.name, \.about, $phone.cleanup) { _ in nil }
                    if phone.cleanup == .medium, let p = Phone.writerProblem { Text("\(p). Until then, Light is used.").font(.subheadline).foregroundStyle(Look.soft).padding(.horizontal, 16).padding(.bottom, 14) }
                }
                part("Keyboard") {
                    pick("Stay ready for", Phone.Ready.allCases, \.name, $phone.ready)
                    Text("After you use the keyboard, the microphone stays open this long so the next dictation starts at once. Sound is thrown away unless you are dictating. iOS shows an orange dot while it is open.").font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.bottom, 14)
                    Hair(); toggle("Autocorrect", $phone.autocorrect)
                    Text("Uses this iPhone’s British English checker, your dictionary and the names in your contacts. To put back what you typed, tap delete straight after.").font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.bottom, 14)
                    Hair(); toggle("Key clicks", $phone.clicks)
                    Hair(); toggle("Buzz when I tap", $phone.haptics)
                    Hair(); toggle("Sound at start and stop", $phone.sounds)
                }
                part("Privacy") {
                    pick("Keep history", Phone.Keep.allCases, \.name, $phone.keep)
                    Hair(); Text("Everything stays on this iPhone. Sound is never saved, and Hark has no internet code.").font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true).padding(16)
                }
                part("Move to and from your Mac") {
                    tap("Send words, snippets and notes", "square.and.arrow.up") { if let u = phone.file() { out = Out(url: u) } else { phone.notice = "The file could not be made" } }
                    Hair(); tap("Bring in a Hark file", "square.and.arrow.down") { picking = true }
                    Hair(); Text("Use AirDrop between the two. History is not included.").font(.subheadline).foregroundStyle(Look.soft).padding(16)
                }
                part("Look") { pick("Theme", Phone.Theme.allCases, \.name, $phone.theme) }
                part("Without the keyboard") {
                    Text("Add Dictate to Control Centre or the Lock Screen, or choose Start or Finish Dictation for the Action Button or Back Tap in Shortcuts. The text goes to your clipboard and History.").font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true).padding(16)
                }
            }
            .page().navigationTitle("Settings")
            .fileImporter(isPresented: $picking, allowedContentTypes: [.hark, .json]) { if case .success(let u) = $0 { bring(u) } }
            .sheet(item: $out, onDismiss: { phone.dropFile() }) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        }
    }
    private func part<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View { VStack(spacing: 10) { Caption(t); Plate(content: c) } }
    private func toggle(_ t: String, _ b: Binding<Bool>) -> some View { Toggle(t, isOn: b).font(.body).foregroundStyle(Look.ink).tint(Look.on).padding(.horizontal, 16).frame(minHeight: 52) }
    private func tap(_ t: String, _ i: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { HStack { Text(t); Spacer(); Image(systemName: i).foregroundStyle(Look.soft) }.font(.body).foregroundStyle(Look.ink).padding(.horizontal, 16).frame(minHeight: 52).contentShape(.rect) }.buttonStyle(.plain) }
    private func pick<T: Hashable & Identifiable>(_ t: String, _ all: [T], _ name: KeyPath<T, String>, _ b: Binding<T>) -> some View {
        HStack { Text(t).font(.body).foregroundStyle(Look.ink); Spacer(); Picker(t, selection: b) { ForEach(all) { Text($0[keyPath: name]).tag($0) } }.labelsHidden().tint(Look.soft) }.padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 52)
    }
    private func choose<T: Hashable & Identifiable>(_ t: String, _ now: String, _ all: [T], _ name: KeyPath<T, String>, _ about: KeyPath<T, String>, _ b: Binding<T>, example: @escaping (T) -> String?) -> some View {
        NavigationLink {
            Group { Plate { ForEach(Array(all.enumerated()), id: \.element.id) { i, x in
                if i > 0 { Hair() }
                Button { b.wrappedValue = x; phone.tapFelt() } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(x[keyPath: name]).font(.body.weight(.semibold)).foregroundStyle(Look.ink); Text(x[keyPath: about]).font(.subheadline).foregroundStyle(Look.soft)
                            if let e = example(x) { Text(e).font(.system(.body, design: .serif).italic()).foregroundStyle(Look.ink).padding(.top, 4) }
                        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(); if b.wrappedValue == x { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Look.ink) }
                    }.padding(16).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(b.wrappedValue == x ? .isSelected : [])
            } } }.page().navigationTitle(t).navigationBarTitleDisplayMode(.inline)
        } label: { HStack(spacing: 8) { Text(t).foregroundStyle(Look.ink); Spacer(); Text(now).foregroundStyle(Look.soft); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.soft.opacity(0.6)) }.font(.body).padding(.horizontal, 16).frame(minHeight: 52).contentShape(.rect) }.buttonStyle(.plain)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

struct InsightsScreen: View {
    @Bindable var phone: Phone
    var body: some View {
        let s = phone.insights
        Group {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.words.formatted()).font(.system(size: 76, weight: .semibold)).tracking(-3).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                Text(s.words == 1 ? "word spoken" : "words spoken").font(.body).opacity(0.7)
                HStack(alignment: .bottom) { fig(s.wordsPerMinute.formatted(), "words a minute"); Spacer(); fig(s.streak.formatted(), s.streak == 1 ? "day in a row" : "days in a row"); Spacer(); fig(s.longestStreak.formatted(), "longest run") }.padding(.top, 26)
            }.foregroundStyle(Look.onBlack).padding(22).frame(maxWidth: .infinity, alignment: .leading).background(Look.black, in: .rect(cornerRadius: 26))
            VStack(spacing: 10) { Caption("The last 15 weeks"); Plate { Days(days: s.days).padding(16) } }
            Plate { line("Dictations", s.dictations.formatted()); Hair(); line("Words tidied for you", s.fixes.formatted()); Hair(); line("Time spent speaking", Duration.seconds(s.seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))) }
        }.page().navigationTitle("Your figures").navigationBarTitleDisplayMode(.inline)
    }
    private func fig(_ n: String, _ l: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(n).font(.system(size: 30, weight: .semibold)).tracking(-0.8).monospacedDigit(); Text(l).font(.footnote).opacity(0.6) }.accessibilityElement(children: .combine) }
    private func line(_ a: String, _ b: String) -> some View { HStack { Text(a).foregroundStyle(Look.ink); Spacer(); Text(b).foregroundStyle(Look.soft).monospacedDigit() }.font(.body).padding(.horizontal, 16).frame(minHeight: 50) }
}

/// A square for each day, darker for more words, with the months named above.
struct Days: View {
    let days: [String: Int]
    private static let weeks = 15
    var body: some View {
        let cal = Calendar(identifier: .iso8601), today = cal.startOfDay(for: .now)
        let start = cal.date(byAdding: .weekOfYear, value: -(Self.weeks - 1), to: cal.dateInterval(of: .weekOfYear, for: today)!.start)!
        let most = max(1, days.values.max() ?? 1)
        HStack(alignment: .top, spacing: 4) {
            ForEach(0..<Self.weeks, id: \.self) { w in
                VStack(spacing: 4) {
                    let monday = cal.date(byAdding: .day, value: w * 7, to: start)!
                    Color.clear.frame(height: 14).overlay(alignment: .leading) { if w == 0 || cal.component(.day, from: monday) <= 7, w < Self.weeks - 1 { Text(monday.formatted(.dateTime.month(.abbreviated))).font(.caption2).foregroundStyle(Look.soft).fixedSize() } }
                    ForEach(0..<7, id: \.self) { d in
                        let day = cal.date(byAdding: .day, value: d, to: monday)!, n = days[Store.day(day)] ?? 0
                        RoundedRectangle(cornerRadius: 4).fill(n == 0 ? Look.well : Look.ink.opacity(0.22 + 0.78 * (Double(n) / Double(most)).squareRoot())).aspectRatio(1, contentMode: .fit).opacity(day > today ? 0 : 1)
                    }
                }
            }
        }.accessibilityElement().accessibilityLabel("You dictated on \(days.count) \(days.count == 1 ? "day" : "days")")
    }
}
