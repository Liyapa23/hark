import HarkCore
import SwiftUI

struct HomeScreen: View {
    @Bindable var phone: Phone
    @Binding var tab: Root.Tab
    var body: some View {
        NavigationStack {
            Group {
                if !phone.isSetUp { SetupPlate(phone: phone) }
                TalkPlate(phone: phone)
                if phone.isSetUp || phone.staysOpen { ReadyPlate(phone: phone) }
                if !phone.entries.isEmpty {
                    VStack(spacing: 10) {
                        HStack { Caption("Latest"); Button("See all") { tab = .history }.font(.subheadline).foregroundStyle(Look.ink).padding(.trailing, 4) }
                        Plate { ForEach(Array(phone.entries.prefix(3).enumerated()), id: \.element.id) { i, e in if i > 0 { Hair() }; EntryRow(phone: phone, e: e) } }
                    }
                }
            }
            .page().navigationTitle("Hark")
        }
    }
}

/// The one black plate: figures while it waits, words while you speak.
struct TalkPlate: View {
    @Bindable var phone: Phone
    private var on: Bool { phone.phase == .listening && phone.source != .note }
    private var writing: Bool { phone.phase == .working }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if on { listening } else { resting }
            Button { phone.tapFelt(); phone.talk(.app) } label: {
                HStack(spacing: 12) {
                    if writing { ProgressView().tint(.black); Text("Writing it down") }
                    else if on { Image(systemName: "checkmark"); Text("Finish") }
                    else { Bars(level: 1, height: 22, still: true); Text("Speak") }
                }
                .font(.title3.weight(.semibold)).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 64)
                .background(Look.onBlack, in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(Press()).disabled(writing || !phone.modelReady).opacity(phone.modelReady ? 1 : 0.4).padding(.top, 22)
            .accessibilityHint(on ? "Stops listening and copies the text" : "Starts listening")
        }
        .padding(20).background(Look.black, in: .rect(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.07), lineWidth: 0.5))
        .animation(.snappy(duration: 0.25), value: phone.phase)
    }
    struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.98 : 1).opacity(c.isPressed ? 0.85 : 1) } }

    private var resting: some View {
        NavigationLink { InsightsScreen(phone: phone) } label: {
            VStack(alignment: .leading, spacing: 20) {
                HStack { Text("Speak, and it is written"); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }.font(.subheadline.weight(.medium)).opacity(0.7)
                HStack(alignment: .bottom, spacing: 16) {
                    figure(phone.wordsThisWeek, "words this week", 1).layoutPriority(1)
                    Spacer(minLength: 0)
                    figure(phone.insights.wordsPerMinute, "a minute", 0.62)
                    Spacer(minLength: 0)
                    figure(phone.insights.streak, phone.insights.streak == 1 ? "day in a row" : "days in a row", 0.4)
                }
            }.foregroundStyle(Look.onBlack).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityHint("Opens your figures")
    }
    private func figure(_ n: Int, _ l: String, _ o: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n.formatted()).font(.system(size: 38, weight: .semibold)).tracking(-1.2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(l).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
        }.opacity(o).accessibilityElement(children: .combine)
    }
    private var listening: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Bars(level: phone.level, height: 34)
                if let b = phone.began { Clock(since: b).font(.system(size: 34, weight: .semibold)).tracking(-1).padding(.leading, 6) }
                Spacer()
                Button { phone.cancel() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44).background(.white.opacity(0.12), in: .circle) }
                    .buttonStyle(Press()).accessibilityLabel("Cancel")
            }
            ZStack(alignment: .topLeading) {
                if phone.words.isEmpty { Text(phone.quiet ? "No sound yet. Is something covering the microphone?" : "Say something").font(.system(size: 21, design: .serif).italic()).opacity(0.5) }
                else { Spoken(words: phone.words) }
            }.frame(height: 112, alignment: .topLeading)
        }.foregroundStyle(Look.onBlack)
    }
}

/// Says plainly whether the microphone is open, and lets the owner change it.
struct ReadyPlate: View {
    @Bindable var phone: Phone
    var body: some View {
        Plate {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(phone.staysOpen ? "Ready for the keyboard" : "Keyboard asleep").font(.body.weight(.semibold)).foregroundStyle(Look.ink)
                    Text(phone.staysOpen ? until : "The first tap on Speak in the keyboard opens Hark. Or switch it on here.").font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Toggle("Ready for the keyboard", isOn: .init(get: { phone.staysOpen }, set: { $0 ? phone.keepOpen() : phone.closeMic() })).labelsHidden().tint(Look.on)
            }.padding(16)
        }
    }
    private var until: String {
        let end = phone.readyUntil.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "until you stop it"
        return "The microphone is open \(end). Sound is thrown away unless you are dictating."
    }
}

struct SetupPlate: View {
    @Bindable var phone: Phone
    var body: some View {
        let steps = [phone.micAllowed, phone.modelReady, phone.keyboardOn, phone.keyboardFull], next = steps.firstIndex(of: false)
        Plate {
            HStack(alignment: .firstTextBaseline) { Text("Set up").font(.title3.weight(.semibold)); Spacer(); Text("\(steps.filter { $0 }.count) of 4").font(.subheadline).foregroundStyle(Look.soft).monospacedDigit() }.padding(16)
            row(1, next == 0, phone.micAllowed, "Microphone", phone.micRefused ? "It was refused. Switch on Microphone in Settings." : "So Hark can hear you.", phone.micRefused ? "Settings" : "Allow") { phone.askForMic() }
            row(2, next == 1, phone.modelReady, "Speech model", phone.modelProblem ?? "Apple’s British English model. It runs on this iPhone.", phone.installing ? "Fetching" : phone.modelProblem == nil ? "Loading" : phone.modelCanCome ? "Get it" : nil, busy: phone.installing || phone.modelProblem == nil) { phone.installModel() }
            row(3, next == 2, phone.keyboardOn, "Hark keyboard", "In Settings, tap Keyboards, then switch on Hark.", "Settings") { phone.openSettings() }
            row(4, next == 3, phone.keyboardFull, "Full Access", "In the same place, switch on Allow Full Access, then open the keyboard once. It lets the keyboard collect your words from Hark, which has no internet code.", "Settings") { phone.openSettings() }
        }
    }
    private func row(_ n: Int, _ now: Bool, _ done: Bool, _ t: String, _ why: String, _ b: String?, busy: Bool = false, _ go: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Hair()
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    if done { Circle().fill(Look.ink); Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Look.plate) }
                    else { Circle().strokeBorder(now ? Look.ink : Look.hair, lineWidth: 1.2); Text("\(n)").font(.footnote.weight(.semibold)).foregroundStyle(now ? Look.ink : Look.soft) }
                }.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.body.weight(.medium)).foregroundStyle(now ? Look.ink : Look.soft)
                    if now { Text(why).font(.subheadline).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 4)
                if now, let b { Button(b, action: go).buttonStyle(InkButton()).disabled(busy).fixedSize() }
            }.padding(.horizontal, 16).padding(.vertical, 13)
        }
    }
}

/// Shown when the keyboard had to open the app. It has one job: get the owner back to where they were.
struct ReturnScreen: View {
    @Bindable var phone: Phone
    @State private var slide = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Bars(level: phone.phase == .listening ? phone.level : 0, height: 40)
                if let b = phone.began, phone.phase == .listening { Clock(since: b).font(.system(size: 40, weight: .semibold)).tracking(-1.2).padding(.leading, 8) }
                Spacer()
                Button { phone.cancel(); phone.showReturn = false } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 48, height: 48).background(.white.opacity(0.12), in: .circle) }.accessibilityLabel("Cancel and close")
            }.padding(.top, 12)
            if phone.phase == .listening || phone.phase == .working { Spoken(words: phone.words, size: 24).frame(height: 150).padding(.top, 24) }
            Spacer()
            Text(title).font(.system(size: 38, weight: .semibold)).tracking(-1).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.body).opacity(0.65).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            if phone.phase == .listening {
                Button("Finish here instead") { phone.tapFelt(); phone.finishHere() }.font(.body.weight(.semibold)).foregroundStyle(Look.onBlack).padding(.top, 20)
            } else if !phone.micAllowed { Button("Allow the microphone") { phone.askForMic() }.buttonStyle(InkButton()).environment(\.colorScheme, .dark).padding(.top, 20) }
            else { Button("Close") { phone.showReturn = false }.font(.body.weight(.semibold)).padding(.top, 20) }
            // A dot sliding along a line, right above the edge the finger should follow.
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: 5)
                Circle().fill(Look.onBlack).frame(width: 26, height: 26).offset(x: slide ? 210 : 0).opacity(slide ? 0.15 : 1)
            }
            .frame(width: 236).frame(maxWidth: .infinity).padding(.top, 44).padding(.bottom, 8).accessibilityHidden(true)
            .onAppear { guard !calm else { return }; withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: false).delay(0.3)) { slide = true } }
        }
        .padding(.horizontal, 26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(Look.onBlack).background(Color(red: 0.03, green: 0.03, blue: 0.03).ignoresSafeArea())
    }
    private var title: String {
        phone.phase == .listening ? "Keep talking. Swipe right along the bottom edge to go back." : phone.phase == .working ? "Writing it down" : phone.micAllowed ? "Swipe right along the bottom edge to go back." : "Hark needs the microphone"
    }
    private var detail: String {
        phone.phase == .listening ? "Tap the tick on the keyboard when you are done. You only need to do this once: Hark then stays ready \(phone.ready == .always ? "until you stop it" : "for \(phone.ready.name)")."
            : phone.micAllowed ? "Then tap Speak on the keyboard." : "Allow it, then go back and tap Speak again."
    }
}
