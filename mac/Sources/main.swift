import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSPopoverDelegate {
    let core = AppCore()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private var watch: Set<AnyCancellable> = []
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        core.applyTheme()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 340, height: 560)
        popover.contentViewController = NSHostingController(rootView: FlyoutView { [weak self] in
            self?.popover.performClose(nil)
            self?.showMain(.speed)
        }.environmentObject(core))
        core.$net.combineLatest(core.$settings).receive(on: DispatchQueue.main).sink { [weak self] n, s in self?.draw(n, s) }.store(in: &watch)
        // Asked to stop from outside (kill, logout scripts): still put the settings back.
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signals.append(src)
        }
        let first = !FileManager.default.fileExists(atPath: AppInfo.file("settings.json").path)
        core.start()
        core.settings.save()
        if first { showMain(nil) }
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { showMain(nil); return true }
    func applicationWillTerminate(_ n: Notification) { core.shutDown() }

    // ---------------------------------------------------------------- menu bar

    private func draw(_ n: NetMonitor.Snapshot, _ s: Settings) {
        guard let b = item.button else { return }
        let up = Format.speed(n.up, bits: s.useBits), down = Format.speed(n.down, bits: s.useBits)
        b.toolTip = "↓ \(down)   ↑ \(up)" + (core.active.map { "\nvia \($0.name)" } ?? "")
        b.setAccessibilityLabel("Download \(down), upload \(up)")
        b.image = s.showSpeed ? MenuBarArt.speed(up: up, down: down, colored: s.coloredArrows, height: NSStatusBar.system.thickness)
            : NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: AppInfo.name)
    }

    @objc private func clicked() {
        guard let b = item.button else { return }
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            let m = menu()
            m.delegate = self
            item.menu = m           // shown by this click, removed again when it closes
            b.performClick(nil)
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        core.startTest()
    }

    func menuDidClose(_ m: NSMenu) { DispatchQueue.main.async { self.item.menu = nil } }

    private func menu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ to: NSMenu? = nil, on: Bool = false, enabled: Bool = true, _ run: @escaping () -> Void) {
            let i = ActionItem(t, run)
            i.state = on ? .on : .off
            i.isEnabled = enabled
            (to ?? m).addItem(i)
        }
        m.autoenablesItems = false
        add("Open \(AppInfo.name)") { self.showMain(nil) }
        add("Run speed test") { self.showMain(.speed); self.core.startTest() }
        m.addItem(.separator())
        add("Show speed in the menu bar", on: core.settings.showSpeed) { self.core.settings.showSpeed.toggle() }
        add("Auto-switch connection", on: core.settings.autoSwitch) { self.core.setAutoSwitch(!self.core.settings.autoSwitch) }
        let use = NSMenu()
        use.autoenablesItems = false
        for (i, a) in core.ordered.enumerated() {
            add(a.isUp ? "\(a.name)  (\(a.kind))" : "\(a.name)  (not connected)", use, on: core.settings.autoSwitch && i == 0, enabled: a.isUp) { self.core.use(a.id) }
        }
        let parent = NSMenuItem(title: "Use connection", action: nil, keyEquivalent: "")
        parent.submenu = use
        parent.isEnabled = !use.items.isEmpty
        m.addItem(parent)
        m.addItem(.separator())
        add("About") { self.showMain(.about) }
        add("Quit") { NSApp.terminate(nil) }
        return m
    }

    // ---------------------------------------------------------------- main window

    static func makeWindow(_ core: AppCore) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = AppInfo.name
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.minSize = NSSize(width: 860, height: 560)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: MainView().environmentObject(core))
        w.setContentSize(NSSize(width: 1080, height: 740))
        return w
    }

    func showMain(_ page: AppCore.Page?) {
        if let page { core.page = page }
        if window == nil {
            window = AppDelegate.makeWindow(core)
            window?.delegate = self
            window?.center()
            window?.setFrameAutosaveName("main")
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }     // back to the menu bar only
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func go() { run() }
}

/// Two small lines, like the Windows taskbar version. A template image, so it follows the menu bar's colour.
enum MenuBarArt {
    static func speed(up: String, down: String, colored: Bool, height: CGFloat) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium), line: CGFloat = 10.5, width: CGFloat = 66
        let img = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            for (i, row) in [("↑", up, NSColor.systemOrange), ("↓", down, NSColor.systemGreen)].enumerated() {
                let y = (height - 2 * line) / 2 + CGFloat(i) * line - 0.5
                let ink = colored ? NSColor.labelColor : .black
                (row.0 as NSString).draw(at: NSPoint(x: 1, y: y), withAttributes: [.font: font, .foregroundColor: colored ? row.2 : ink])
                let text = row.1 as NSString, a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
                text.draw(at: NSPoint(x: width - text.size(withAttributes: a).width - 1, y: y), withAttributes: a)
            }
            return true
        }
        img.isTemplate = !colored
        return img
    }
}

// -------------------------------------------------------------------- start

let args = CommandLine.arguments
func argument(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

if let pid = argument("--watch").flatMap(Int32.init) { SystemProxy.watch(pid); exit(0) }
if args.contains("--self-test") { SelfTest.run(argument("--self-test")) }
if let dir = argument("--icon") { Pictures.iconset(dir); exit(0) }

let app = NSApplication.shared
if let dir = argument("--pictures") { Pictures.pages(dir); exit(0) }
let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-").filter { $0.processIdentifier != getpid() }
if let other = others.first, let url = other.bundleURL {
    // Already running: opening it again shows its window.
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    sleep(1)
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
