import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// What the Lock Screen and Dynamic Island show while the microphone is open.
struct ListeningActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case waiting, listening, working }
        var phase: Phase
        var began: Date?
        var ends: Date?
    }
}

/// Buttons outside the app ask for these. The system runs them inside the app, which fills in the actions when it starts.
@MainActor
enum Desk {
    static var start: (() async throws -> Void)?
    /// Finishes and gives back the text.
    static var finish: (() async throws -> String)?
    static var closeMic: (() -> Void)?
    static var isListening: (() -> Bool)?
    struct Trouble: Error, CustomLocalizedStringResourceConvertible {
        let s: String
        var localizedStringResource: LocalizedStringResource { "\(s)" }
    }
    static let notReady = Trouble(s: "Open Hark once first")
}

// The buttons below are built into both the app and the widgets. They stay out of the Shortcuts app, because iOS may then
// look for them in the widgets, where there is no list of shortcuts. What Shortcuts shows is in App/Shortcuts.swift.

struct FinishDictation: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Dictation"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let go = Desk.finish else { throw Desk.notReady }
        return .result(value: try await go())
    }
}

/// One button for both, on the Lock Screen and in Control Centre.
struct ToggleDictation: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Finish Dictation"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult {
        guard let on = Desk.isListening, let start = Desk.start, let finish = Desk.finish else { throw Desk.notReady }
        if on() { _ = try await finish() } else { try await start() }
        return .result()
    }
}

/// Turns the microphone off when Hark is waiting between dictations.
struct CloseMicrophone: LiveActivityIntent {
    static let title: LocalizedStringResource = "Turn Off Microphone"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult { Desk.closeMic?(); return .result() }
}

enum Kinds { static let control = "hark.control", lock = "hark.lock" }
