import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct HarkWidgets: WidgetBundle {
    var body: some Widget { LockWidget(); TalkControl(); ListeningLive() }
}

// MARK: Control Centre and the Action Button
/// A plain button, not a switch. iOS does not refresh a control while Control Centre is closed, so a switch could say
/// it was listening long after it had finished. The Dynamic Island shows what is really happening.
struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Kinds.control) {
            ControlWidgetButton(action: ToggleDictation()) { Label("Dictate", systemImage: "waveform") }.tint(.black)
        }
        .displayName("Dictate")
        .description("Start or finish a dictation. The text goes to the clipboard.")
    }
}

// MARK: Lock Screen
/// Also a plain button. The Live Activity beside it shows whether Hark is listening.
struct LockWidget: Widget {
    struct Item: TimelineEntry { var date: Date }
    struct Provider: TimelineProvider {
        func placeholder(in: Context) -> Item { .init(date: .now) }
        func getSnapshot(in: Context, completion: @escaping (Item) -> Void) { completion(.init(date: .now)) }
        func getTimeline(in: Context, completion: @escaping (Timeline<Item>) -> Void) { completion(.init(entries: [.init(date: .now)], policy: .never)) }
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Kinds.lock, provider: Provider()) { _ in Face().containerBackground(.clear, for: .widget) }
            .configurationDisplayName("Dictate").description("Start or finish a dictation. The text goes to the clipboard.")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
    struct Face: View {
        @Environment(\.widgetFamily) var family
        var body: some View {
            Button(intent: ToggleDictation()) {
                if family == .accessoryCircular {
                    ZStack { AccessoryWidgetBackground(); Bars(level: 1, height: 26, still: true) }
                } else {
                    HStack(spacing: 10) { Bars(level: 1, height: 26, still: true); VStack(alignment: .leading) { Text("Dictate").font(.headline); Text("Tap to start or finish").font(.caption) }; Spacer(minLength: 0) }
                }
            }.buttonStyle(.plain).accessibilityLabel("Start or finish dictation")
        }
    }
}

// MARK: Live Activity
struct ListeningLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningActivity.self) { c in
            HStack(spacing: 14) {
                Bars(level: c.state.phase == .listening && !c.isStale ? 1 : 0.2, height: 30, still: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(c)).font(.headline)
                    detail(c).font(.subheadline).opacity(0.7)
                }
                Spacer(minLength: 8)
                action(c)
            }
            .padding(16).foregroundStyle(Look.onBlack)
            .activityBackgroundTint(Color(red: 0.04, green: 0.04, blue: 0.04)).activitySystemActionForegroundColor(Look.onBlack)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Bars(level: 1, height: 26, still: true).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.center) { VStack(spacing: 1) { Text(title(c)).font(.headline); detail(c).font(.caption).opacity(0.7) } }
                DynamicIslandExpandedRegion(.trailing) { action(c) }
            } compactLeading: { Bars(level: 1, height: 16, still: true).padding(.leading, 4) }
            compactTrailing: {
                if c.isStale { Image(systemName: "mic.slash").font(.caption) }
                else if c.state.phase == .listening, let b = c.state.began { Text(timerInterval: b...b.addingTimeInterval(1200), countsDown: false).monospacedDigit().font(.caption).frame(maxWidth: 40) }
                else { Image(systemName: c.state.phase == .working ? "ellipsis" : "mic").font(.caption) }
            } minimal: { Bars(level: 1, height: 14, still: true) }
            .keylineTint(.white)
        }
    }
    private typealias Now = ActivityViewContext<ListeningActivity>
    /// Stale means Hark stopped renewing it, so iOS has closed Hark.
    private func title(_ c: Now) -> String {
        if c.isStale { return "Hark has closed" }
        return switch c.state.phase { case .waiting: "Hark is ready"; case .listening: "Listening"; case .working: "Writing it down" }
    }
    @ViewBuilder private func detail(_ c: Now) -> some View {
        if c.isStale { Text("Open it to find your words") } else { switch c.state.phase {
        case .listening: if let b = c.state.began { Text(timerInterval: b...b.addingTimeInterval(1200), countsDown: false).monospacedDigit() }
        case .waiting: if let e = c.state.ends { Text("Microphone off at \(e.formatted(date: .omitted, time: .shortened))") } else { Text("Microphone on until you stop it") }
        case .working: Text("One moment")
        } }
    }
    @ViewBuilder private func action(_ c: Now) -> some View {
        if !c.isStale { switch c.state.phase {
        case .listening: Button(intent: FinishDictation()) { knob("checkmark") }.buttonStyle(.plain).accessibilityLabel("Finish")
        case .waiting: Button(intent: CloseMicrophone()) { knob("mic.slash") }.buttonStyle(.plain).accessibilityLabel("Turn off microphone")
        case .working: ProgressView().tint(Look.onBlack)
        } }
    }
    private func knob(_ n: String) -> some View { Image(systemName: n).font(.system(size: 17, weight: .semibold)).foregroundStyle(.black).frame(width: 44, height: 44).background(Look.onBlack, in: .circle) }
}
