import AppKit
import AVFoundation
import HarkCore
import SwiftUI

enum AVAuth {
    static var asked: Bool { AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined }
    static func ask() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
}

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--check") { Task { await Check.run(Array(args.drop { $0 != "--check" }.dropFirst())); exit(0) }; RunLoop.main.run() }
        if args.contains("--check-paste") { Task { @MainActor in exit(await PasteCheck.run() ? 0 : 1) }; RunLoop.main.run() }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate(shots: args.firstIndex(of: "--shots").map { args[$0 + 1] })
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var model: Model!, bar: BarPanel!, item: NSStatusItem!, window: NSWindow?
    private let shots: String?
    private var awake: NSObjectProtocol?
    init(shots: String?) { self.shots = shots }

    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--check-tap") { Task { await LiveCheck.tap(TalkKey(rawValue: UserDefaults.standard.string(forKey: "talkKey") ?? "") ?? .fn); exit(0) }; return }
        if CommandLine.arguments.contains("--check-live") { Task { await LiveCheck.run(); exit(0) }; return }
        if let shots { Shots.take(into: shots); return }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hark")
        do { model = Model(store: try Store(folder: folder)) } catch {
            let a = NSAlert(); a.messageText = "Hark could not open its files"; a.informativeText = error.localizedDescription; a.runModal(); NSApp.terminate(nil); return
        }
        // Without this macOS slows down apps with no window, and the first press after a while would be missed or late.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Listening for the talk key")
        if CommandLine.arguments.contains("--import-flow") { model.importFlow(); Log.note(model.notice ?? "") }
        model.openWindow = { [weak self] in self?.showWindow() }
        bar = BarPanel(model: model)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Hark")
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        NSApp.mainMenu = Self.mainMenu()
        Task {
            await model.launch()
            if !model.ready { showWindow() }
        }
        // Notices when a permission is switched on, so there is nothing to restart.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let m = self?.model, !m.micAllowed || !m.keysAllowed { m.checkPermissions() } } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.model.keys.reset(); self?.model.cancel() } }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { if shots == nil { showWindow() }; return true }
    func applicationDidBecomeActive(_ n: Notification) { model?.checkPermissions() }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let head = NSMenuItem(title: model.ready ? "Hold \(model.talkKey.short) and speak" : "Hark needs setting up", action: nil, keyEquivalent: ""); head.isEnabled = false; m.addItem(head)
        m.addItem(.separator())
        add(m, "Open Hark", #selector(openMain)); add(m, "Copy last dictation", #selector(copyLast))
        m.addItem(.separator()); add(m, "Quit Hark", #selector(quit))
    }
    private func add(_ m: NSMenu, _ t: String, _ s: Selector) { let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; m.addItem(i) }
    @objc private func openMain() { showWindow() }
    @objc private func copyLast() { model.copyLast() }
    @objc private func quit() { NSApp.terminate(nil) }

    func showWindow() {
        if window == nil {
            let w = Self.makeWindow(MainView(model: model)); w.delegate = self; w.center(); w.setFrameAutosaveName("main"); window = w
        }
        NSApp.setActivationPolicy(.regular); NSApp.activate(); window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }

    static func makeWindow(_ v: some View) -> NSWindow {
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.title = "Hark"; w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = false
        w.contentView = NSHostingView(rootView: v); return w
    }
    /// Without this, ⌘C and ⌘V would not work in the window's own text boxes.
    static func mainMenu() -> NSMenu {
        let main = NSMenu(), app = NSMenu(), edit = NSMenu(title: "Edit"), win = NSMenu(title: "Window")
        app.addItem(withTitle: "Quit Hark", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z"); edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"); edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"); edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for m in [app, edit, win] { let i = NSMenuItem(); i.submenu = m; main.addItem(i) }
        return main
    }
}
