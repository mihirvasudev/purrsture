import AppKit
import SwiftUI

/// The app's one big idea: a spirit level. The bubble sits between the ticks while you're upright
/// and drifts away as your posture does.
enum VialState { case level, drifting, alert, off, away }

struct SpiritLevel: View {
    /// -1...1, 0 = centred. |offset| = 1 means the trigger level.
    var offset: Double
    var state: VialState
    var height: CGFloat = 58

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let inset: CGFloat = h * 0.2
            let glass = CGRect(x: inset * 1.6, y: inset, width: w - inset * 3.2, height: h - inset * 2)
            let bubbleW = glass.height * 1.25, bubbleH = glass.height * 0.62
            let travel = (glass.width - bubbleW) / 2 - 4
            let clamped = max(-1.25, min(1.25, offset)) / 1.25
            let bx = glass.midX + travel * clamped
            let tickGap = bubbleW / 2 + 3

            ZStack {
                // Brass housing with an offset ink shadow.
                RoundedRectangle(cornerRadius: h * 0.28, style: .continuous).fill(Ink.hairline).offset(x: Ink.shadow, y: Ink.shadow)
                RoundedRectangle(cornerRadius: h * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [Ink.brass.opacity(0.85), Ink.brass, Ink.brass.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: h * 0.28, style: .continuous).strokeBorder(Ink.hairline, lineWidth: Ink.stroke)
                // Screws.
                ForEach([inset * 0.8, w - inset * 0.8], id: \.self) { x in
                    ZStack {
                        Circle().fill(Ink.brass.opacity(0.6)).overlay(Circle().strokeBorder(Ink.hairline, lineWidth: 1))
                        Rectangle().fill(Ink.hairline).frame(width: h * 0.13, height: 1).rotationEffect(.degrees(x < w / 2 ? 35 : -20))
                    }
                    .frame(width: h * 0.16, height: h * 0.16)
                    .position(x: x, y: h / 2)
                }
                // Glass vial with fluid.
                Capsule()
                    .fill(LinearGradient(colors: fluid, startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: Ink.stroke))
                    .overlay(Capsule().fill(Color.white.opacity(0.28)).frame(height: glass.height * 0.16).offset(y: -glass.height * 0.24).padding(.horizontal, glass.height * 0.5))
                    .frame(width: glass.width, height: glass.height)
                    .position(x: glass.midX, y: glass.midY)
                // Ticks.
                ForEach([-tickGap, tickGap], id: \.self) { dx in
                    Rectangle().fill(tickColor).frame(width: 1.6, height: glass.height + 6).position(x: glass.midX + dx, y: glass.midY)
                }
                // Bubble.
                if state != .off {
                    Ellipse()
                        .fill(Ink.cream.opacity(state == .away ? 0.5 : 0.92))
                        .overlay(Ellipse().strokeBorder(Ink.hairline, lineWidth: 1.3))
                        .overlay(Ellipse().fill(Color.white).frame(width: bubbleW * 0.32, height: bubbleH * 0.22).offset(x: -bubbleW * 0.14, y: -bubbleH * 0.18))
                        .frame(width: bubbleW, height: bubbleH)
                        .position(x: bx, y: glass.midY)
                        .animation(.spring(response: 0.9, dampingFraction: 0.62), value: bx)
                }
            }
        }
        .frame(height: height)
    }

    private var fluid: [Color] {
        switch state {
        case .off: return [Ink.paperDeep, Ink.paperDeep.opacity(0.8)]
        case .away: return [Ink.spirit.opacity(0.45), Ink.spirit.opacity(0.35)]
        default: return [Ink.spirit.opacity(0.92), Ink.spirit, Ink.spiritDeep.opacity(0.9)]
        }
    }

    private var tickColor: Color { state == .alert ? Ink.signal : Ink.hairline }
}

/// The menu-bar glyph: a little cat head, drawn as a template so it suits light and dark menu bars.
/// It tilts as you lean, droops its ears when you slouch, fills in when it's nudging, and sleeps when paused.
enum MenuGlyph {
    static func image(offset: Double, state: VialState) -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: 11, y: 8.5)
            if state == .drifting || state == .alert { ctx.rotate(by: -CGFloat(max(-1.2, min(1.2, offset))) * 0.22) }
            NSColor.black.set()
            let droop = state == .alert || state == .drifting
            // Head with two ears, as one outline.
            let head = NSBezierPath()
            head.move(to: NSPoint(x: -7, y: 2))
            head.line(to: NSPoint(x: droop ? -8.6 : -6.6, y: droop ? 6.2 : 8.6))   // left ear tip
            head.line(to: NSPoint(x: -2.6, y: 5.2))
            head.curve(to: NSPoint(x: 2.6, y: 5.2), controlPoint1: NSPoint(x: -1, y: 5.8), controlPoint2: NSPoint(x: 1, y: 5.8))
            head.line(to: NSPoint(x: droop ? 8.6 : 6.6, y: droop ? 6.2 : 8.6))     // right ear tip
            head.line(to: NSPoint(x: 7, y: 2))
            head.curve(to: NSPoint(x: 0, y: -6.6), controlPoint1: NSPoint(x: 8.2, y: -3.6), controlPoint2: NSPoint(x: 4.6, y: -6.6))
            head.curve(to: NSPoint(x: -7, y: 2), controlPoint1: NSPoint(x: -4.6, y: -6.6), controlPoint2: NSPoint(x: -8.2, y: -3.6))
            head.close()
            head.lineWidth = 1.4
            head.lineJoinStyle = .round
            if state == .away { head.setLineDash([1.6, 1.4], count: 2, phase: 0) }
            if state == .alert { head.fill() } else { head.stroke() }

            // Face: cut out of the filled head when alerting.
            if state == .alert { ctx.setBlendMode(.clear) }
            switch state {
            case .off:
                for x in [-3.0, 3.0] {
                    let e = NSBezierPath(); e.move(to: NSPoint(x: x - 1.6, y: 0)); e.curve(to: NSPoint(x: x + 1.6, y: 0), controlPoint1: NSPoint(x: x - 0.8, y: -1.3), controlPoint2: NSPoint(x: x + 0.8, y: -1.3))
                    e.lineWidth = 1.1; e.lineCapStyle = .round; e.stroke()
                }
            case .alert:
                for x in [-3.0, 3.0] { NSBezierPath(ovalIn: NSRect(x: x - 1.5, y: -1.4, width: 3, height: 3.2)).fill() }
            default:
                for x in [-3.0, 3.0] { NSBezierPath(ovalIn: NSRect(x: x - 1.1, y: -1, width: 2.2, height: 2.6)).fill() }
            }
            if state == .level {   // a little smile
                let m = NSBezierPath(); m.move(to: NSPoint(x: -1.4, y: -3.4)); m.curve(to: NSPoint(x: 1.4, y: -3.4), controlPoint1: NSPoint(x: -0.6, y: -4.4), controlPoint2: NSPoint(x: 0.6, y: -4.4))
                m.lineWidth = 0.9; m.lineCapStyle = .round; m.stroke()
            }
            ctx.setBlendMode(.normal)
            return true
        }
        img.isTemplate = true
        return img
    }
}
