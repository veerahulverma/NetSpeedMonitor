import SwiftUI

/// Same colours as the Windows app.
extension Color {
    private static func pair(_ dark: UInt32, _ light: UInt32, _ da: Double = 1, _ la: Double = 1) -> Color {
        func c(_ v: UInt32, _ a: Double) -> NSColor {
            NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: a)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark, da) : c(light, la) })
    }
    static let page = pair(0x202020, 0xF3F3F3), card = pair(0x2B2B2B, 0xFFFFFF), edge = pair(0x1C1C1C, 0xE5E5E5)
    static let ink = pair(0xFFFFFF, 0x1A1A1A), muted = pair(0xABABAB, 0x5F5F5F)
    static let accent = pair(0x60CDFF, 0x005FB8), onAccent = pair(0x000000, 0xFFFFFF)
    static let selected = pair(0xFFFFFF, 0x000000, 0.08, 0.06), track = pair(0x3A3A3A, 0xE6E6E6), grid = pair(0x454545, 0xD5D5D5)
    static let down = pair(0x6CCB5F, 0x0F7B0F), up = pair(0xFFB454, 0xC25400), bad = pair(0xFF99A4, 0xC42B1C), warn = pair(0xFCE100, 0x9D5D00)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.edge))
    }
}

struct IconTile: View {
    let name: String
    var color = Color.accent
    var body: some View {
        Image(systemName: name).font(.system(size: 16)).foregroundStyle(color).frame(width: 36, height: 36)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
    }
}

struct Pill: View {
    let text: String
    var color = Color.down
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 2).background(color.opacity(0.14), in: Capsule()).fixedSize()
    }
}

struct Accent: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.onAccent).padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color.accent.opacity(!enabled ? 0.4 : c.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Icon, title, explanation, and a control on the right.
struct Row<Control: View>: View {
    let icon: String, title: String
    var detail = ""
    var color = Color.accent
    @ViewBuilder var control: Control
    var body: some View {
        HStack(spacing: 14) {
            IconTile(name: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control
        }
    }
}

struct Heading: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 14, weight: .semibold)).padding(.top, 8).accessibilityAddTraits(.isHeader) }
}

struct Note: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true) }
}

func icon(forKind k: String) -> String {
    switch k {
    case "Wi-Fi": return "wifi"
    case "USB tethering": return "iphone"
    case "Mobile broadband": return "antenna.radiowaves.left.and.right"
    case "Combined": return "arrow.up.arrow.down"
    case "Bluetooth": return "dot.radiowaves.right"
    default: return "cable.connector"
    }
}

/// The app icon, drawn in code (also used to make the .icns file).
enum IconArt {
    static func image(_ size: CGFloat, margin: CGFloat = 0.04) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let m = size * margin, s = size - 2 * m
            let shape = NSBezierPath(roundedRect: NSRect(x: m, y: m, width: s, height: s), xRadius: s * 0.22, yRadius: s * 0.22)
            NSGradient(starting: NSColor(srgbRed: 0.145, green: 0.549, blue: 0.941, alpha: 1),
                       ending: NSColor(srgbRed: 0.31, green: 0.184, blue: 0.71, alpha: 1))?.draw(in: shape, angle: 45)
            func arrow(_ x: CGFloat, _ down: Bool, _ c: NSColor) {
                let cx = m + s * x, top = m + s * 0.2, bottom = m + s * 0.8, shaft = s * 0.1, head = s * 0.17
                let tip = down ? bottom : top, back = down ? bottom - head * 1.1 : top + head * 1.1
                c.setFill()
                NSRect(x: cx - shaft / 2, y: down ? top : back - 0.5, width: shaft, height: (down ? back - top : bottom - back) + 0.5).fill()
                let p = NSBezierPath()
                p.move(to: NSPoint(x: cx - head, y: back)); p.line(to: NSPoint(x: cx + head, y: back)); p.line(to: NSPoint(x: cx, y: tip)); p.close()
                p.fill()
            }
            arrow(0.36, true, NSColor(srgbRed: 0.725, green: 0.965, blue: 0.792, alpha: 1))
            arrow(0.64, false, NSColor(srgbRed: 1, green: 0.835, blue: 0.62, alpha: 1))
            return true
        }
    }
}

struct GridLines: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for i in 0...4 {
                let y = r.height * CGFloat(i) / 4
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: r.width, y: y))
            }
        }
    }
}

struct TrafficLine: Shape {
    let values: [Double], top: Double
    var filled = false
    func path(in r: CGRect) -> Path {
        let step = r.width / CGFloat(max(1, values.count - 1))
        var points = values.enumerated().map { i, v in CGPoint(x: step * CGFloat(i), y: r.height * CGFloat(1 - v / top)) }
        if filled { points += [CGPoint(x: r.width, y: r.height), CGPoint(x: 0, y: r.height)] }
        return Path { p in p.addLines(points); if filled { p.closeSubpath() } }
    }
}

struct Chart: View {
    let down: [Double], up: [Double], bits: Bool
    private var top: Double {
        let most = max(down.max() ?? 0, up.max() ?? 0, 100 * 1024) * 1.15
        let unit = pow(2, floor(log2(most)))
        return [1, 1.25, 1.5, 2].map { $0 * unit }.first { $0 >= most } ?? most
    }
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                GridLines().stroke(Color.grid, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                TrafficLine(values: down, top: top, filled: true)
                    .fill(LinearGradient(colors: [.down.opacity(0.4), .down.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                TrafficLine(values: down, top: top).stroke(Color.down, lineWidth: 2)
                TrafficLine(values: up, top: top).stroke(Color.up, lineWidth: 2)
            }
            VStack(alignment: .leading) {
                ForEach(0..<5) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    Text(Format.speed(top * Double(4 - i) / 4, bits: bits)).font(.system(size: 10)).foregroundStyle(Color.muted)
                }
            }.frame(width: 62, alignment: .leading)
        }
        .accessibilityElement().accessibilityLabel("Traffic in the last 60 seconds")
    }
}

struct Gauge: View {
    let value: Double, phase: TestPhase, caption: String, testing: Bool
    private var top: Double {
        phase == .ping ? 200 : [10, 25, 50, 100, 250, 500, 1000, 2500, 10000].first { $0 >= value } ?? 10000
    }
    private var color: Color { phase == .upload ? .up : phase == .ping ? .accent : .down }
    private func arc(_ to: Double) -> some Shape { Circle().trim(from: 0, to: 2.0 / 3 * to).rotation(.degrees(150)) }
    var body: some View {
        ZStack {
            arc(1).stroke(Color.track, style: StrokeStyle(lineWidth: 13, lineCap: .round))
            if value > 0 { arc(min(1, value / top)).stroke(color, style: StrokeStyle(lineWidth: 13, lineCap: .round)).animation(.easeOut(duration: 0.25), value: value) }
            VStack(spacing: 2) {
                Text(testing || value > 0 ? phase.rawValue : "READY").font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                Text(value > 0 ? String(format: value >= 100 || phase == .ping ? "%.0f" : "%.1f", value) : "0").font(.system(size: 44, weight: .semibold)).monospacedDigit()
                Text(phase == .ping ? "ms" : "Mbps").font(.system(size: 13)).foregroundStyle(Color.muted)
                Text(caption).font(.system(size: 12)).foregroundStyle(Color.muted).lineLimit(1).padding(.top, 6).frame(maxWidth: 170)
            }
        }
        .frame(width: 220, height: 220).padding(.top, 12).padding(.bottom, -30)
        .accessibilityElement(children: .combine)
    }
}
