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

/// An extra mouse button that works like the talk key.
enum TalkButton: Int, CaseIterable, Identifiable {
    case none = 0, middle = 2, back = 3, forward = 4
    var id: Int { rawValue }
    var name: String { switch self { case .none: "None"; case .middle: "Middle button"; case .back: "Back button (4)"; case .forward: "Forward button (5)" } }
}

/// A shortcut the owner can change. Always has Control, Option or Command in it, so it can never block a letter.
struct Shortcut: Codable, Hashable {
    var code: Int64, mods: UInt64, name: String
    static let all: CGEventFlags = [.maskControl, .maskCommand, .maskAlternate, .maskShift]
    var shown: String { let f = CGEventFlags(rawValue: mods); return (f.contains(.maskControl) ? "⌃" : "") + (f.contains(.maskAlternate) ? "⌥" : "") + (f.contains(.maskShift) ? "⇧" : "") + (f.contains(.maskCommand) ? "⌘" : "") + name }
    func matches(_ c: Int64, _ m: CGEventFlags) -> Bool { c == code && m.rawValue == mods }
    init(code: Int64, mods: UInt64, name: String) { self.code = code; self.mods = mods; self.name = name }
    init?(_ e: NSEvent) {
        var m: CGEventFlags = []
        if e.modifierFlags.contains(.control) { m.insert(.maskControl) }; if e.modifierFlags.contains(.option) { m.insert(.maskAlternate) }; if e.modifierFlags.contains(.command) { m.insert(.maskCommand) }
        guard !m.isEmpty else { return nil }; if e.modifierFlags.contains(.shift) { m.insert(.maskShift) }
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑", 51: "⌫"]
        let n = special[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased(); guard !n.isEmpty, n.unicodeScalars.allSatisfy({ $0.value < 0xF700 && $0.value > 31 || special[e.keyCode] != nil }) else { return nil }
        self.init(code: Int64(e.keyCode), mods: m.rawValue, name: n)
    }
    /// Everyday shortcuts that would be a nuisance to lose.
    var isTaken: Bool { mods == CGEventFlags.maskCommand.rawValue && [0, 6, 7, 8, 9, 1, 12, 13, 17, 45, 35, 3, 48, 49, 51].contains(code) || (mods == CGEventFlags([.maskControl, .maskAlternate]).rawValue && [18, 19, 20, 21, 23, 22, 26, 28, 25, 29].contains(code)) }
}
enum Job: String, CaseIterable, Identifiable { case pasteLast, copyLast, notes
    var id: String { rawValue }
    var name: String { switch self { case .pasteLast: "Paste the last one again"; case .copyLast: "Copy the last one"; case .notes: "Open the scratchpad" } }
    var usual: Shortcut { let cc = CGEventFlags([.maskControl, .maskCommand]).rawValue; return switch self { case .pasteLast: .init(code: 9, mods: cc, name: "V"); case .copyLast: .init(code: 8, mods: cc, name: "C"); case .notes: .init(code: 1, mods: CGEventFlags([.maskControl, .maskAlternate]).rawValue, name: "S") } } }

/// Watches for the talk key from any app. It looks at key codes only, keeps nothing, and runs on its own
/// thread so a busy app can never slow down typing.
final class Keys: @unchecked Sendable {
    static let ourMark: Int64 = 0x4841524B   // marks key presses we send ourselves, so we ignore them
    private var machine = HoldMachine()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private let lock = NSLock()
    private var _key: TalkKey
    private var _typed = 0, _button = TalkButton.none, _slots: Set<Int> = [], _wantsEscape = false, _shortcuts = [Job: Shortcut](), _paused = false
    private var buttonDown = false
    var key: TalkKey { get { lock.withLock { _key } } set { lock.withLock { _key = newValue } } }
    /// Counts key presses (not which keys), to tell whether anything was typed since the last paste.
    var typed: Int { lock.withLock { _typed } }
    var button: TalkButton { get { lock.withLock { _button } } set { lock.withLock { _button = newValue } } }
    /// The number keys that have a transform on them. The rest stay ordinary keys.
    var slots: Set<Int> { get { lock.withLock { _slots } } set { lock.withLock { _slots = newValue } } }
    /// True while a rewrite is running, so Escape stops it.
    var wantsEscape: Bool { get { lock.withLock { _wantsEscape } } set { lock.withLock { _wantsEscape = newValue } } }
    var shortcuts: [Job: Shortcut] { get { lock.withLock { _shortcuts } } set { lock.withLock { _shortcuts = newValue } } }
    /// While the owner is choosing a new shortcut.
    var paused: Bool { get { lock.withLock { _paused } } set { lock.withLock { _paused = newValue } } }
    var onTransform: ((Int) -> Void)?
    var onNotes: (() -> Void)?
    var onEscape: (() -> Void)?
    var onAction: ((HoldMachine.Action) -> Void)?
    var onPasteLast: (() -> Void)?
    var onCopyLast: (() -> Void)?
    init(key: TalkKey) { _key = key }

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.otherMouseDown.rawValue | 1 << CGEventType.otherMouseUp.rawValue)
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

    /// A click on the bar.
    func send(_ ev: HoldMachine.Event) { if let loop { CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { _ = self.go(ev, ProcessInfo.processInfo.systemUptime) }; CFRunLoopWakeUp(loop) } }

    private static let digits: [Int64: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 29: 0]

    /// Returns true to hide the key press from the app in front.
    private func see(_ type: CGEventType, _ e: CGEvent) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime, key = self.key
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Log.note("key listener was switched off by macOS (\(type == .tapDisabledByTimeout ? "too slow" : "by user input")); switched back on")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // We may have missed the release while switched off.
            if machine.isActive, !buttonDown, CGEventSource.flagsState(.hidSystemState).rawValue & key.mask == 0 { return go(.release, now) }
            return false
        }
        if e.getIntegerValueField(.eventSourceUserData) == Self.ourMark { return false }
        if type == .otherMouseDown || type == .otherMouseUp {
            let b = Int(e.getIntegerValueField(.mouseEventButtonNumber))
            guard b == button.rawValue, b != 0 else { return false }
            buttonDown = type == .otherMouseDown
            _ = go(buttonDown ? .press : .release, now); return true
        }
        let code = e.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged {
            if code == key.code {
                let down = e.flags.rawValue & key.mask != 0
                let hide = go(down ? .press : .release, now)
                if down, key != .rightControl, e.flags.contains(.maskControl) { _ = go(.control, now) }
                return hide || key == .fn   // keeps macOS from opening the emoji picker
            }
            if code == 56 || code == 60, e.flags.contains(.maskShift) { return go(.shift, now) }
            if code == 59 || code == 62, e.flags.contains(.maskControl) { return go(.control, now) }
            return false
        }
        guard type == .keyDown else { return false }
        if code == 179 { return key == .fn }   // the "Globe" press macOS adds after Fn; not a key anyone typed
        lock.withLock { _typed &+= 1 }
        if paused { return false }
        let mods = e.flags.intersection(Shortcut.all)
        if let job = shortcuts.first(where: { $0.value.matches(code, mods) })?.key { DispatchQueue.main.async { switch job { case .pasteLast: self.onPasteLast?(); case .copyLast: self.onCopyLast?(); case .notes: self.onNotes?() } }; return true }
        if mods == [.maskControl, .maskAlternate] {
            if let n = Self.digits[code], slots.contains(n) { DispatchQueue.main.async { self.onTransform?(n) }; return true }
        }
        if code == 53, wantsEscape { DispatchQueue.main.async { self.onEscape?() }; return true }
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
