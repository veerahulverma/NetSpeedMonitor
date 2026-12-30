import AppKit
import SwiftUI

/// Used by build.sh and the tests: the icon, and pictures of every page with sample numbers.
enum Pictures {
    /// Draws its switches in colour, like the window in front.
    final class ActiveWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    static func png(_ image: NSImage, _ px: Int, _ to: URL) {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: to)
    }

    static func iconset(_ dir: String) {
        for s in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = s * scale
                png(IconArt.image(CGFloat(px), margin: 0.1), px, URL(fileURLWithPath: dir).appendingPathComponent("icon_\(s)x\(s)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }

    static func save(_ v: NSView, _ to: URL) {
        for _ in 0..<4 { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: to)
    }

    static func pages(_ dir: String) {
        let out = URL(fileURLWithPath: dir), core = AppCore(sampleData: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (name, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            NSApp.appearance = NSAppearance(named: look)
            let w = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: MainView().environmentObject(core))
            w.orderFrontRegardless()
            for p in AppCore.Page.allCases {
                core.page = p
                save(w.contentView!, out.appendingPathComponent("\(p.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))-\(name).png"))
            }
            w.orderOut(nil)
            let f = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
            f.contentView = NSHostingView(rootView: FlyoutView().environmentObject(core))
            f.orderFrontRegardless()
            save(f.contentView!, out.appendingPathComponent("menu-bar-window-\(name).png"))
            f.orderOut(nil)
        }
        let bar = MenuBarArt.speed(up: "1.1 MB/s", down: "14.2 MB/s", colored: false, height: 22)
        if let t = bar.tiffRepresentation, let r = NSBitmapImageRep(data: t) { try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("menu-bar.png")) }
    }
}
