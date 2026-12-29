import Foundation

/// Decides what the talk key means. No timers or system calls in here, so it can be tested exactly.
///
/// Hold and speak, let go to finish. Double-tap, or press Space while holding, to keep listening hands-free;
/// press the key again to finish. Escape cancels. Any other key while holding means it was a shortcut, so cancel.
public struct HoldMachine {
    public enum Event: Equatable { case press, release, space, shift, control, escape, otherKey, tick, clickStart, clickFinish, clickCancel }
    public enum Action: Equatable, Sendable { case start, finish, cancel, handsFree, tidy, command }
    enum State: Equatable {
        case idle
        case holding(since: TimeInterval)
        case tapped(at: TimeInterval)      // a quick tap: still recording, waiting to see if a second tap comes
        case locked(since: TimeInterval)
        case lockedPress                   // the press that ends hands-free; its release means nothing
    }

    public static let tapLength: TimeInterval = 0.25
    public static let doubleTapGap: TimeInterval = 0.35
    /// Ending hands-free this soon after it began means it was started by mistake.
    public static let mistake: TimeInterval = 0.5

    var state: State = .idle
    public init() {}

    public var isActive: Bool { state != .idle && state != .lockedPress }
    public var needsTick: Bool { if case .tapped = state { return true } else { return false } }

    /// Returns what to do, and whether the key press should be hidden from the app in front.
    public mutating func handle(_ e: Event, at t: TimeInterval) -> (actions: [Action], swallow: Bool) {
        switch (state, e) {
        case (.idle, .press):
            state = .holding(since: t); return ([.start], false)

        case (.holding(let since), .release):
            if t - since < Self.tapLength { state = .tapped(at: t); return ([], false) }
            state = .idle; return ([.finish], false)
        case (.holding, .space):
            state = .locked(since: t); return ([.handsFree], true)
        case (.holding, .control), (.locked, .control):
            return ([.command], false)
        case (.holding, .shift), (.locked, .shift):
            return ([.tidy], false)
        case (.holding, .otherKey):
            state = .idle; return ([.cancel], false)

        case (.tapped(let at), .press):
            if t - at <= Self.doubleTapGap { state = .locked(since: t); return ([.handsFree], false) }
            state = .holding(since: t); return ([.cancel, .start], false)
        case (.tapped(let at), .tick):
            if t - at > Self.doubleTapGap { state = .idle; return ([.cancel], false) }
            return ([], false)
        case (.tapped, .otherKey), (.tapped, .space):
            state = .idle; return ([.cancel], false)

        case (.locked(let since), .press):
            state = .lockedPress; return ([t - since < Self.mistake ? .cancel : .finish], false)
        case (.lockedPress, .release):
            state = .idle; return ([], false)

        // The bar on screen, clicked with the mouse.
        case (.idle, .clickStart), (.lockedPress, .clickStart):
            state = .locked(since: t); return ([.start, .handsFree], false)
        case (.locked, .clickFinish):
            state = .idle; return ([.finish], false)
        case (.locked, .clickCancel), (.holding, .clickCancel), (.tapped, .clickCancel):
            state = .idle; return ([.cancel], false)

        case (.holding, .escape), (.tapped, .escape), (.locked, .escape):
            state = .idle; return ([.cancel], true)
        default:
            return ([], false)
        }
    }

    /// Called when recording stopped for another reason (microphone lost, for example).
    public mutating func reset() { state = .idle }
}
