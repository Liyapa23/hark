import AppKit
import HarkCore

enum TalkKey: String, CaseIterable, Identifiable {
    case fn, rightOption, rightCommand, rightControl
    var id: String { rawValue }
    var name: String { switch self { case .rightOption: "Right Option ⌥"; case .rightCommand: "Right Command ⌘"; case .rightControl: "Right Control ⌃"; case .fn: "Fn / Globe" } }
    var short: String { switch self { case .rightOption: "right ⌥"; case .rightCommand: "right ⌘"; case .rightControl: "right ⌃"; case .fn: "Fn" } }
    var code: Int64 { switch self { case .rightOption: 61; case .rightCommand: 54; case .rightControl: 62; case .fn: 63 } }
    /// The bit that is set while this exact key (not its left-hand twin) is down.
    var mask: UInt64 { switch self { case .rightOption: 0x40; case .rightCommand: 0x10; case .rightControl: 0x2000; case .fn: 0x800000 } }
}

/// Watches for the talk key from any app. It looks at key codes only, keeps nothing, and runs on its own
/// thread so a busy app can never slow down typing.
final class Keys: @unchecked Sendable {
    static let ourMark: Int64 = 0x4841524B   // marks key presses we send ourselves, so we ignore them
    private var machine = HoldMachine()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private let lock = NSLock()
    private var _key: TalkKey
    private var _typed = 0
    var key: TalkKey { get { lock.withLock { _key } } set { lock.withLock { _key = newValue } } }
    /// Counts key presses (not which keys), to tell whether anything was typed since the last paste.
    var typed: Int { lock.withLock { _typed } }
    var onAction: ((HoldMachine.Action) -> Void)?
    var onPasteLast: (() -> Void)?
    var onCopyLast: (() -> Void)?
    init(key: TalkKey) { _key = key }

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, ref in
            Unmanaged<Keys>.fromOpaque(ref!).takeUnretainedValue().see(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        let th = Thread { [weak self] in
            self?.loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        th.name = "hark.keys"; th.qualityOfService = .userInteractive; th.start()
        return true
    }

    /// Forget the current hold, for example when the microphone failed.
    func reset() { if let loop { CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { self.machine.reset() }; CFRunLoopWakeUp(loop) } }

    /// Returns true to hide the key press from the app in front.
    private func see(_ type: CGEventType, _ e: CGEvent) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime, key = self.key
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Log.note("key listener was switched off by macOS (\(type == .tapDisabledByTimeout ? "too slow" : "by user input")); switched back on")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // We may have missed the release while switched off.
            if machine.isActive, CGEventSource.flagsState(.hidSystemState).rawValue & key.mask == 0 { return go(.release, now) }
            return false
        }
        if e.getIntegerValueField(.eventSourceUserData) == Self.ourMark { return false }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged {
            if code == key.code {
                let hide = go(e.flags.rawValue & key.mask != 0 ? .press : .release, now)
                return hide || key == .fn   // keeps macOS from opening the emoji picker
            }
            if code == 56 || code == 60, e.flags.contains(.maskShift) { return go(.shift, now) }
            return false
        }
        guard type == .keyDown else { return false }
        if code == 179 { return key == .fn }   // the "Globe" press macOS adds after Fn; not a key anyone typed
        lock.withLock { _typed &+= 1 }
        if code == 9, e.flags.contains([.maskControl, .maskCommand]), !e.flags.contains(.maskAlternate) { DispatchQueue.main.async { self.onPasteLast?() }; return true }
        if code == 8, e.flags.contains([.maskControl, .maskCommand]), !e.flags.contains(.maskAlternate) { DispatchQueue.main.async { self.onCopyLast?() }; return true }
        return go(code == 53 ? .escape : code == 49 ? .space : .otherKey, now)
    }

    private func go(_ ev: HoldMachine.Event, _ t: TimeInterval) -> Bool {
        let r = machine.handle(ev, at: t)
        for a in r.actions { DispatchQueue.main.async { self.onAction?(a) } }
        if machine.needsTick, ev != .tick, let loop {
            CFRunLoopAddTimer(loop, CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + HoldMachine.doubleTapGap + 0.01, 0, 0, 0) { [weak self] _ in
                _ = self?.go(.tick, ProcessInfo.processInfo.systemUptime)
            }, .commonModes)
        }
        return r.swallow
    }
}
