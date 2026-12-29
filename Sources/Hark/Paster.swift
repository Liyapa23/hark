import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text into whatever app is in front, then puts the clipboard back as it was.
@MainActor
final class Paster: NSObject, NSPasteboardItemDataProvider {
    enum Outcome: Equatable { case pasted(afterMs: Int), leftOnClipboard, blockedByPasswordField }

    private let board: NSPasteboard
    private let send: @MainActor () -> Void
    private var saved: (count: Int, items: [[NSPasteboard.PasteboardType: Data]])?
    private var text = "", posted: CFAbsoluteTime = 0, lastRead: CFAbsoluteTime?
    private static let hidden = [NSPasteboard.PasteboardType("org.nspasteboard.TransientType"), .init("org.nspasteboard.ConcealedType")]

    init(board: NSPasteboard = .general, send: @escaping @MainActor () -> Void = Paster.pressPaste) { self.board = board; self.send = send }

    /// Copies what is on the clipboard now, while the owner is still speaking, so release is quick.
    func remember() {
        guard saved?.count != board.changeCount else { return }
        let items = (board.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
        saved = (board.changeCount, items)
    }

    func paste(_ s: String) async -> Outcome {
        if IsSecureEventInputEnabled() { leave(s); return .blockedByPasswordField }
        remember()
        text = s; lastRead = nil
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])   // tells us the moment the other app reads it
        for t in Self.hidden { item.setData(Data(), forType: t) }
        board.prepareForNewContents(with: .currentHostOnly)   // keeps it off the iPhone's shared clipboard
        board.writeObjects([item])
        let ours = board.changeCount
        posted = CFAbsoluteTimeGetCurrent()
        send()
        while lastRead == nil, CFAbsoluteTimeGetCurrent() - posted < 1.5, board.changeCount == ours { try? await Task.sleep(for: .milliseconds(4)) }
        guard let first = lastRead else {
            if board.changeCount == ours { leave(s) }
            return .leftOnClipboard
        }
        let ms = Int((first - posted) * 1000)
        Task { await restore(ours) }
        return .pasted(afterMs: ms)
    }

    /// Waits until the app has finished reading (some read twice), then puts the old clipboard back.
    func restore(_ ours: Int) async {
        while let r = lastRead, CFAbsoluteTimeGetCurrent() - r < 0.3 { try? await Task.sleep(for: .milliseconds(30)) }
        guard board.changeCount == ours, let saved else { return }   // something new was copied: leave it
        board.clearContents()
        let items = saved.items.filter { !$0.isEmpty }.map { d in let i = NSPasteboardItem(); for (t, v) in d { i.setData(v, forType: t) }; return i }
        if !items.isEmpty { board.writeObjects(items) }
        self.saved = (board.changeCount, saved.items)
    }

    /// The selected text, for apps that do not share it through Accessibility. Presses Copy, then puts the clipboard back.
    func copySelection() async -> String? {
        if IsSecureEventInputEnabled() { return nil }
        remember(); let was = board.changeCount
        Self.press(kVK_ANSI_C)
        for _ in 0..<60 where board.changeCount == was { try? await Task.sleep(for: .milliseconds(5)) }
        guard board.changeCount != was else { return nil }
        let s = board.string(forType: .string)
        lastRead = nil; await restore(board.changeCount)
        return s
    }

    func leave(_ s: String) { board.clearContents(); board.setString(s, forType: .string) }

    // macOS always asks for the text on the main thread.
    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        MainActor.assumeIsolated { _ = item.setString(text, forType: type); lastRead = CFAbsoluteTimeGetCurrent() }
    }

    static func pressPaste() { press(kVK_ANSI_V) }
    static func press(_ key: Int) {
        let src = CGEventSource(stateID: .privateState)
        src?.userData = Keys.ourMark
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down)
            e?.flags = .maskCommand
            e?.setIntegerValueField(.eventSourceUserData, value: Keys.ourMark)
            e?.post(tap: .cghidEventTap)
        }
    }
}

/// Reads the few characters before the cursor, so new text gets a space and the right capital.
enum Cursor {
    /// The text box in use, never a password box.
    static func box(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let el = f as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.15)
        return text(el, kAXSubroleAttribute) == kAXSecureTextFieldSubrole ? nil : el
    }
    static func text(_ el: AXUIElement, _ name: String) -> String? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v as? String : nil }
    static func selected(pid: pid_t) -> String? { box(pid: pid).flatMap { text($0, kAXSelectedTextAttribute) } }
    /// The title of the window in front, to tell Gmail from the rest of a browser.
    static func title(pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.15); var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success, let w, CFGetTypeID(w) == AXUIElementGetTypeID() else { return "" }
        return text(w as! AXUIElement, kAXTitleAttribute) ?? ""
    }

    static func before(pid: pid_t) -> String? {
        guard let el = box(pid: pid) else { return nil }
        var r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &r) == .success, let r, CFGetTypeID(r) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(r as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }
        if range.location == 0 { return "" }
        let n = min(12, range.location)
        var want = CFRange(location: range.location - n, length: n), s: CFTypeRef?
        guard let v = AXValueCreate(.cfRange, &want), AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, v, &s) == .success else { return nil }
        return s as? String
    }
}
