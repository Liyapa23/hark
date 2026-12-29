import ActivityKit
import AppIntents

// These are only in the app, never in the widgets, so iOS always runs them in the app.
// The ones that start are also Live Activity intents. Without that iOS refuses the Live Activity while Hark is in the
// background, and a recording started from outside the app must show one.

/// One button for both: the best fit for the Action Button and Back Tap.
struct StartOrFinishShortcut: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Finish Dictation"
    static let description = IntentDescription("Starts listening. Run it again to finish. The text goes to the clipboard and History.")
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult {
        guard let on = Desk.isListening, let start = Desk.start, let finish = Desk.finish else { throw Desk.notReady }
        if on() { _ = try await finish() } else { try await start() }
        return .result()
    }
}

struct StartShortcut: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Dictation"
    static let description = IntentDescription("Hark starts listening, without opening the app.")
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult {
        guard let go = Desk.start else { throw Desk.notReady }
        try await go(); return .result()
    }
}

struct FinishShortcut: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Dictation"
    static let description = IntentDescription("Hark stops listening. The text goes to the clipboard and History.")
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let go = Desk.finish else { throw Desk.notReady }
        return .result(value: try await go())
    }
}

struct HarkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartOrFinishShortcut(), phrases: ["Dictate with \(.applicationName)", "Start or finish \(.applicationName)"], shortTitle: "Start or finish", systemImageName: "waveform")
        AppShortcut(intent: StartShortcut(), phrases: ["Start \(.applicationName)", "Start dictating with \(.applicationName)"], shortTitle: "Start", systemImageName: "mic")
        AppShortcut(intent: FinishShortcut(), phrases: ["Finish \(.applicationName)", "Stop \(.applicationName)"], shortTitle: "Finish", systemImageName: "checkmark")
    }
}
