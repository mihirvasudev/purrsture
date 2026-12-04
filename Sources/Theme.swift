import AppKit
import SwiftUI

/// Plumb's look: a mid-century Swiss drafting-instrument catalogue meets a 1950s physiotherapy chart.
/// Bone paper, graphite ink hairlines, spirit-level green, brass, a hard offset "misregistered" shadow.
/// See Design/STYLE.md.
enum Ink {
    static let paper = dynamic(0xEFE8D8, 0x161A18)
    static let paperDeep = dynamic(0xE3D9C3, 0x1E2320)
    static let card = dynamic(0xFBF7EE, 0x222824)
    static let ink = dynamic(0x1F2522, 0xECE5D3)
    static let inkSoft = dynamic(0x5E6660, 0xA7A898)
    static let hairline = dynamic(0x1F2522, 0x050706)
    static let spirit = dynamic(0xB9CF4E, 0xA9C23F)
    static let spiritDeep = dynamic(0x7E9A23, 0x8CA82E)
    static let brass = dynamic(0xB8862F, 0xD09A3A)
    static let signal = dynamic(0xD2462E, 0xE2603F)
    static let slate = dynamic(0x3E5A6B, 0x7C9DB0)
    static let cream = Color(hex: 0xFBF7EE)
    static let graphite = Color(hex: 0x1F2522)

    static func display(_ size: CGFloat) -> Font { .custom("AvenirNextCondensed-Heavy", size: size) }
    static func demi(_ size: CGFloat) -> Font { .custom("AvenirNextCondensed-DemiBold", size: size) }
    static func label(_ size: CGFloat = 10) -> Font { .system(size: size, weight: .bold, design: .monospaced) }

    static let radius: CGFloat = 14
    static let stroke: CGFloat = 1.5
    static let shadow: CGFloat = 3

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }

    /// Colour for a score where 1.0 is the trigger: green, then brass, then signal red.
    static func level(_ score: Double) -> Color {
        score >= 1 ? signal : (score >= 0.6 ? brass : spiritDeep)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

// MARK: - Surfaces

struct InkCard: ViewModifier {
    var fill: Color = Ink.card
    var radius: CGFloat = Ink.radius
    var shadow: CGFloat = Ink.shadow
    func body(content: Content) -> some View {
        content.background {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Ink.hairline).offset(x: shadow, y: shadow)
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Ink.hairline, lineWidth: Ink.stroke)
            }
        }
    }
}

extension View {
    func inkCard(fill: Color = Ink.card, radius: CGFloat = Ink.radius, shadow: CGFloat = Ink.shadow) -> some View {
        modifier(InkCard(fill: fill, radius: radius, shadow: shadow))
    }
    func paper() -> some View { background { PaperGrain() } }
}

/// Bone paper with a fine print speckle (drawn once, tiled).
struct PaperGrain: View {
    var color: Color = Ink.paper
    static let tile: NSImage = {
        let size = 160
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        var rng = SeededRandom(seed: 7)
        for _ in 0..<520 {
            let x = Double(rng.next() % UInt64(size)), y = Double(rng.next() % UInt64(size))
            let r = 0.35 + Double(rng.next() % 100) / 160
            NSColor(white: 0.1, alpha: 0.05 + Double(rng.next() % 100) / 1400).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: r, height: r)).fill()
        }
        img.unlockFocus()
        return img
    }()
    var body: some View {
        ZStack {
            color
            Image(nsImage: Self.tile).resizable(resizingMode: .tile).blendMode(.multiply)
        }
    }
}

struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

// MARK: - Bits

/// Monospaced uppercase label, tracked out like a catalogue caption.
struct Caption: View {
    let text: String
    var color: Color = Ink.inkSoft
    var size: CGFloat = 9.5
    var body: some View {
        Text(text).font(Ink.label(size)).textCase(.uppercase).tracking(1.1).foregroundStyle(color)
    }
}

/// A small lamp + label in an ink outline, e.g. "● CAMERA ON".
struct LampChip: View {
    let on: Bool
    let text: String
    var color: Color = Ink.signal
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(on ? color : Color.clear)
                .overlay(Circle().strokeBorder(Ink.hairline, lineWidth: 1.2))
                .frame(width: 8, height: 8)
                .shadow(color: on ? color.opacity(0.7) : .clear, radius: 3)
            Text(text).font(Ink.label(9.5)).tracking(1).textCase(.uppercase).foregroundStyle(Ink.ink)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(Ink.card))
        .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: 1.2))
    }
}

/// Pill button that sinks into its offset shadow when pressed.
struct InkButtonStyle: ButtonStyle {
    var fill: Color = Ink.ink
    var foreground: Color = Ink.paper
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        let d: CGFloat = compact ? 2 : 3
        configuration.label
            .font(compact ? Ink.label(10.5) : Ink.demi(17))
            .textCase(compact ? .uppercase : nil)
            .tracking(compact ? 0.9 : 0.2)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 12 : 20)
            .padding(.vertical, compact ? 7 : 11)
            .frame(maxWidth: compact ? nil : .infinity)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: Ink.stroke))
            .offset(x: p ? d : 0, y: p ? d : 0)
            .background(Capsule().fill(Ink.hairline).offset(x: d, y: d))
            .contentShape(Capsule())
            .animation(.spring(response: 0.15, dampingFraction: 0.7), value: p)
    }
}

extension ButtonStyle where Self == InkButtonStyle {
    static func ink(_ fill: Color = Ink.ink, foreground: Color = Ink.paper, compact: Bool = false) -> InkButtonStyle {
        InkButtonStyle(fill: fill, foreground: foreground, compact: compact)
    }
}

/// A row of ink-outlined chips; the chosen one is filled.
struct ChipRow<T: Hashable>: View {
    let options: [T]
    let selected: T
    let title: (T) -> String
    let pick: (T) -> Void
    var body: some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.self) { o in
                let on = o == selected
                Button { pick(o) } label: {
                    Text(title(o))
                        .font(Ink.label(10)).tracking(0.6).textCase(.uppercase)
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? Ink.paper : Ink.ink)
                        .padding(.vertical, 6).frame(maxWidth: .infinity)
                        .background(Capsule().fill(on ? Ink.ink : Ink.card))
                        .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: 1.2))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ToggleChip: View {
    let title: String
    let isOn: Bool
    let help: String
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "checkmark" : "plus").font(.system(size: 8, weight: .black))
                Text(title).font(Ink.label(10)).tracking(0.6).textCase(.uppercase).lineLimit(1).fixedSize()
            }
            .foregroundStyle(isOn ? Ink.graphite : Ink.ink)
            .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity)
            .background(Capsule().fill(isOn ? Ink.spirit : Ink.card))
            .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Ruler ticks, as on a drafting scale.
struct Ruler: View {
    var count = 21
    var body: some View {
        Canvas { ctx, size in
            for i in 0..<count {
                let x = size.width * Double(i) / Double(count - 1)
                let h = i % 10 == 0 ? size.height : (i % 5 == 0 ? size.height * 0.66 : size.height * 0.4)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                ctx.stroke(p, with: .color(Ink.inkSoft.opacity(0.7)), lineWidth: 0.8)
            }
        }
    }
}
