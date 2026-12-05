import AppKit
import AVFoundation
import SwiftUI

// MARK: - Cat

enum CatArt {
    static var cache: [Mood: NSImage] = [:]
    static func image(_ mood: Mood) -> NSImage? {
        if let i = cache[mood] { return i }
        let i = NSImage(contentsOf: resourceDir.appendingPathComponent("cat/\(mood.rawValue).png"))
        cache[mood] = i
        return i
    }
}

/// The cat, with a little breathing bob so it feels alive.
struct Cat: View {
    var mood: Mood
    var size: CGFloat
    var breathe = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !breathe)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let s = breathe ? 1 + 0.012 * sin(t * (mood == .asleep ? 1.4 : 2.2)) : 1
            Group {
                if let img = CatArt.image(mood) {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "cat.fill").resizable().aspectRatio(contentMode: .fit).foregroundStyle(Ink.slate)
                }
            }
            .scaleEffect(x: 1, y: s, anchor: .bottom)
        }
        .frame(width: size, height: size, alignment: .bottom)
        .id(mood)
        .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity), removal: .opacity))
    }
}

/// A speech bubble: ink-outlined card with a tail on the left or bottom.
struct SpeechBubble: View {
    let text: String
    var caption: String?
    var tail: Edge = .leading
    var maxWidth: CGFloat = 210
    var accent: Color? = nil
    var textSize: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text)
                .font(.system(size: textSize, weight: textSize > 13 ? .heavy : .semibold, design: .rounded))
                .foregroundStyle(Ink.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let caption { Caption(text: caption, color: accent ?? Ink.inkSoft, size: 8.5) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: maxWidth, alignment: .leading)
        .inkCard(radius: 14, shadow: 2.5)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent ?? .clear, lineWidth: 2.5))
        .overlay(alignment: tail == .leading ? .leading : .bottomLeading) { tailShape }
    }

    private var tailShape: some View {
        BubbleTail()
            .fill(Ink.card)
            .overlay(BubbleTail().stroke(Ink.hairline, lineWidth: Ink.stroke))
            .frame(width: 12, height: 14)
            .rotationEffect(.degrees(tail == .leading ? 0 : -90))
            .offset(x: tail == .leading ? -10.5 : 22, y: tail == .leading ? 6 : 11)
    }
}

struct BubbleTail: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX + 0.5, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.midY + 2), control: CGPoint(x: r.midX, y: r.minY + 2))
        p.addQuadCurve(to: CGPoint(x: r.maxX + 0.5, y: r.maxY), control: CGPoint(x: r.midX, y: r.midY + 3))
        return p
    }
}

// MARK: - Popover

struct PopoverView: View {
    @ObservedObject var m: Monitor
    var openCalibration: () -> Void
    var quit: () -> Void
    @State private var tuning = false
    @State private var contentHeight: CGFloat = 640

    /// The popover never grows past the screen; when Tuning makes it taller, it scrolls.
    var scrolls = true   // snapshots render without the scroll view (ImageRenderer can't draw one)

    @ViewBuilder var body: some View {
        if scrolls { scrolling } else { content.paper() }
    }

    private var scrolling: some View {
        let maxHeight = (NSScreen.main?.visibleFrame.height ?? 800) - 30
        return ScrollView(.vertical, showsIndicators: contentHeight > maxHeight) {
            content
                .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        }
        .scrollDisabled(contentHeight <= maxHeight)
        .frame(width: 360, height: min(contentHeight, maxHeight))
        .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
        .paper()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if m.suspectCalibration && m.mode == .running { suspectBanner }
            hero
            if m.mode == .running && !m.away { gauges }
            stats
            controls
            tuningSection
            footer
        }
        .padding(18)
        .frame(width: 360)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: m.mood)
    }

    private var suspectBanner: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "questionmark.circle.fill").font(.system(size: 18)).foregroundStyle(Ink.brass)
            VStack(alignment: .leading, spacing: 2) {
                Text("I've been nagging nonstop.").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.ink)
                Text("If you're actually sitting well, your setup changed. Recalibrate?").font(.system(size: 11)).foregroundStyle(Ink.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Recalibrate") { openCalibration() }.buttonStyle(.ink(Ink.brass, foreground: Ink.graphite, compact: true))
        }
        .padding(12)
        .inkCard(fill: Ink.paperDeep, radius: 12, shadow: 2)
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 0) {
                Text("Purr").font(Ink.display(27)).foregroundStyle(Ink.ink)
                Text("sture").font(Ink.display(27)).foregroundStyle(Ink.slate)
            }
            Spacer()
            LampChip(on: m.cameraOn, text: m.cameraOn ? "Camera on" : "Camera off", color: Ink.signal)
                .help(m.cameraOn ? "The camera is watching (frames stay on this Mac and are never saved)" : "The camera is off")
        }
    }

    private var bubbleText: String {
        if let p = m.problem { return p }
        switch m.mode {
        case .paused: return "Zzz… wake me when you want a posture buddy."
        case .calibrating: return "Hold still, I'm memorising your best self."
        case .running:
            if m.away { return "Where'd you go? I'll wait." }
            if m.lookingAway { return "Looking elsewhere? I'll wait till you're back on this screen." }
            if let w = m.worstIssue { return m.alerted ? (m.line ?? w.command) : "Hmm… \(w.command.lowercased()), maybe?" }
            if let c = m.clearedAt, Date().timeIntervalSince(c) < 5, let l = m.line { return l }
            return ["Looking tall. I approve.", "Spine: excellent. Carry on.", "Very upright. Very majestic."][Int(m.sessionStart.timeIntervalSince1970) % 3]
        }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Cat(mood: m.mood, size: 118)
                    .offset(x: CGFloat(m.levelOffset) * 4)
                VStack(alignment: .leading, spacing: 8) {
                    Text(m.headline)
                        .font(Ink.display(26))
                        .foregroundStyle(m.alerted ? Ink.signal : Ink.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    SpeechBubble(text: bubbleText, tail: .leading, maxWidth: 190)
                        .padding(.leading, 8)
                }
                Spacer(minLength: 0)
            }
            SpiritLevel(offset: m.levelOffset, state: m.vialState, height: 44)
                .padding(.horizontal, 6)
                .padding(.top, -4)
            HStack {
                Caption(text: statusCaption)
                Spacer()
                if let n = m.secondsToNudge { Caption(text: "nudge in \(n)s", color: Ink.brass) }
            }
            .padding(.top, 8)
        }
        .padding(14)
        .inkCard()
    }

    private var statusCaption: String {
        switch m.mode {
        case .paused: return "camera off · nothing is watching"
        case .calibrating: return "calibrating"
        case .running:
            if m.away { return "waiting for you to come back" }
            if m.lookingAway { return "not judging while you look away" }
            if let u = m.uprightSince, m.active.isEmpty { return "in level for \(duration(Date().timeIntervalSince(u)))" }
            if m.nagLevel > 0 { return "nag level \(m.nagLevel) of 4" }
            return "drifting from your baseline"
        }
    }

    private var gauges: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Caption(text: "Readings", color: Ink.ink)
                Spacer()
                Caption(text: "│ = nudge line")
            }
            ForEach(Issue.allCases, id: \.self) { i in
                let usesShoulders = i == .lean || i == .techNeck
                Gauge(title: i.shortTitle, score: m.scores[i] ?? 0, trigger: m.sensitivity, on: m.active.contains(i),
                      note: usesShoulders && !m.shouldersSeen ? "head only" : nil)
            }
        }
        .padding(14)
        .inkCard()
    }

    private var stats: some View {
        HStack(spacing: 0) {
            Stat(value: "\(Int((m.uprightShare * 100).rounded()))%", label: "upright")
            Divider().frame(height: 28)
            Stat(value: "\(m.nudges)", label: m.nudges == 1 ? "nudge" : "nudges")
            Divider().frame(height: 28)
            Stat(value: duration(Date().timeIntervalSince(m.sessionStart)), label: "this session")
        }
        .padding(.vertical, 8)
        .inkCard(fill: Ink.paperDeep, radius: 12, shadow: 2)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if m.mode == .paused {
                Button { m.resume() } label: { Label("Wake up", systemImage: "eye") }
                    .buttonStyle(.ink(Ink.ink))
            } else {
                Menu {
                    Button("Nap until I wake you") { m.pause(minutes: nil) }
                    Button("Nap 30 minutes") { m.pause(minutes: 30) }
                    Button("Nap 1 hour") { m.pause(minutes: 60) }
                } label: {
                    Label("Nap", systemImage: "moon.zzz.fill")
                } primaryAction: { m.pause(minutes: nil) }
                .menuStyle(.button)
                .buttonStyle(.ink(Ink.ink))
                .menuIndicator(.visible)
            }
            Button { openCalibration() } label: { Label("Recalibrate", systemImage: "scope") }
                .buttonStyle(.ink(Ink.card, foreground: Ink.ink))
        }
    }

    private var tuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { tuning.toggle() } } label: {
                HStack {
                    Caption(text: "Tuning", color: Ink.ink)
                    Rectangle().fill(Ink.hairline.opacity(0.25)).frame(height: 1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(tuning ? 180 : 0)).foregroundStyle(Ink.ink)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if tuning {
                Caption(text: "Nudge after")
                ChipRow(options: [10.0, 15, 30, 60, 120], selected: m.delay, title: { $0 < 60 ? "\(Int($0))s" : "\(Int($0 / 60))m" }) { m.delay = $0 }
                Caption(text: "Fussiness")
                ChipRow(options: [0.75, 1.0, 1.35], selected: m.sensitivity, title: { $0 < 1 ? "Strict" : ($0 > 1 ? "Chill" : "Normal") }) { m.sensitivity = $0 }
                HStack(spacing: 6) {
                    ToggleChip(title: "Voice", isOn: m.voiceOn, help: "The cat speaks its nudges out loud") { m.voiceOn.toggle() }
                    ToggleChip(title: "Banners", isOn: m.bannersOn, help: "Also send a macOS notification") { m.bannersOn.toggle() }
                }
                HStack(spacing: 6) {
                    ToggleChip(title: "Log stats", isOn: m.logOn, help: "Write per-minute posture totals to a local CSV") { m.logOn.toggle() }
                    ToggleChip(title: "At login", isOn: m.openAtLogin, help: "Open Purrsture when you log in") { m.toggleLogin() }
                }
                ToggleChip(title: "Get meaner if I ignore it", isOn: m.escalate,
                           help: "Nag again after 40 s, 60 s, 90 s, then every 2 minutes, getting sassier each time") { m.escalate.toggle() }
                if m.logOn {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([m.logURL]) } label: { Caption(text: "Show log in Finder →", color: Ink.slate) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(Ink.inkSoft)
            Caption(text: "On-device · no network · nothing saved", size: 8.5)
            Spacer()
            Button("Quit") { quit() }.buttonStyle(.ink(Ink.card, foreground: Ink.ink, compact: true))
        }
    }
}

struct Gauge: View {
    let title: String
    let score: Double
    let trigger: Double
    let on: Bool
    var note: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11.5, weight: on ? .bold : .medium))
                .foregroundStyle(on ? Ink.signal : Ink.ink)
                .frame(width: 92, alignment: .leading)
            GeometryReader { g in
                let full = trigger * 1.6
                let w = g.size.width
                let x = w * CGFloat(min(1, max(0, score) / full))
                let tx = w * CGFloat(trigger / full)
                ZStack(alignment: .leading) {
                    Capsule().fill(Ink.paperDeep)
                    Capsule().fill(Ink.level(score / trigger)).frame(width: max(8, x))
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: x)
                    Capsule().strokeBorder(Ink.hairline, lineWidth: 1.2)
                    Rectangle().fill(Ink.hairline).frame(width: 1.5, height: g.size.height + 6).offset(x: tx)
                }
            }
            .frame(height: 9)
            Caption(text: note ?? "", size: 7.5).frame(width: 52, alignment: .trailing)
        }
    }
}

struct Stat: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 1) {
            Text(value).font(Ink.display(20)).foregroundStyle(Ink.ink).monospacedDigit()
            Caption(text: label, size: 8)
        }
        .frame(maxWidth: .infinity)
    }
}

func duration(_ s: Double) -> String {
    let m = Int(s) / 60
    if m < 1 { return "\(Int(s))s" }
    if m < 60 { return "\(m)m" }
    return "\(m / 60)h \(m % 60)m"
}

// MARK: - Nudge pop-up (bottom-right, clear of macOS notifications)

struct NudgeView: View {
    @ObservedObject var m: Monitor
    var dismiss: () -> Void

    var openCalibration: () -> Void = {}

    var body: some View {
        let cleared = m.mood == .happy
        let level = cleared ? 0 : m.nagLevel
        let caption: String? = cleared ? "back in level ✓" : m.worstIssue.map { i in
            level >= 2 ? "nag \(level) of 4 · \(i.shortTitle)" : "\(i.shortTitle) · click to dismiss"
        }
        HStack(alignment: .bottom, spacing: 2) {
            VStack(alignment: .trailing, spacing: 6) {
                SpeechBubble(text: m.line ?? (m.worstIssue?.command ?? "Nice."), caption: caption, tail: .leading,
                             maxWidth: level >= 4 ? 250 : 230, accent: level >= 3 ? Ink.signal : (level == 2 ? Ink.brass : nil),
                             textSize: level >= 4 ? 15 : 13)
                if m.suspectCalibration && !cleared {
                    Button("Sitting well? Recalibrate") { openCalibration() }
                        .buttonStyle(.ink(Ink.card, foreground: Ink.ink, compact: true))
                }
            }
            .padding(.bottom, 56)
            // Past the second nag, the cat gets agitated.
            TimelineView(.animation(minimumInterval: 1 / 30, paused: level < 3)) { t in
                let w = level >= 3 ? sin(t.date.timeIntervalSinceReferenceDate * (level >= 4 ? 22 : 14)) * (level >= 4 ? 4 : 2.5) : 0
                Cat(mood: m.mood, size: level >= 4 ? 150 : 132)
                    .rotationEffect(.degrees(w), anchor: .bottom)
            }
        }
        .padding(.trailing, 6)
        .frame(width: 400, height: 190, alignment: .bottomTrailing)
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: m.mood)
    }
}

// MARK: - Calibration

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = true
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = layer
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}


/// What the cat sees: tracked eyes, nose and shoulders drawn over the (mirrored) camera preview.
struct TrackingOverlay: View {
    let m: Metrics?
    var body: some View {
        Canvas { ctx, size in
            guard let m else { return }
            // Map a normalised image point (y up) into a mirrored, aspect-filled view.
            let a = m.aspect
            let viewA = size.width / size.height
            let (dw, dh) = viewA > a ? (size.width, size.width / a) : (size.height * a, size.height)
            let ox = (dw - size.width) / 2, oy = (dh - size.height) / 2
            func p(_ k: String) -> CGPoint? {
                guard let v = m.points[k], v.count == 2 else { return nil }
                return CGPoint(x: (1 - v[0]) * dw - ox, y: (1 - v[1]) * dh - oy)
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: CGFloat) {
                var path = Path(); path.move(to: a); path.addLine(to: b)
                ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
            func dot(_ q: CGPoint, _ c: Color, _ r: CGFloat) {
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(c))
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(Ink.graphite), lineWidth: 1)
            }
            if let l = p("ls"), let r = p("rs") {
                line(l, r, Ink.brass, 3)
                if let e1 = p("le"), let e2 = p("re") {
                    let mid = CGPoint(x: (e1.x + e2.x) / 2, y: (e1.y + e2.y) / 2)
                    let smid = CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2)
                    line(mid, smid, Ink.cream.opacity(0.7), 1.5)
                }
                dot(l, Ink.brass, 5); dot(r, Ink.brass, 5)
            }
            if let e1 = p("le"), let e2 = p("re") {
                line(e1, e2, Ink.spirit, 2)
                dot(e1, Ink.spirit, 4.5); dot(e2, Ink.spirit, 4.5)
            }
            if let n = p("nose") { dot(n, Ink.cream, 3.5) }
        }
        .allowsHitTesting(false)
    }
}

struct CalibrationView: View {
    @ObservedObject var m: Monitor
    var showPreview = true
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Ink.display(30)).foregroundStyle(Ink.ink).lineLimit(1)
                Spacer()
                LampChip(on: m.cameraOn, text: m.cameraOn ? "Camera on · stays on this Mac" : "Camera starting…")
            }
            stepper
            HStack(alignment: .top, spacing: 18) {
                mirror
                VStack(alignment: .leading, spacing: 12) {
                    side
                    Spacer(minLength: 0)
                    action
                }
                .frame(width: 236)
            }
        }
        .padding(22)
        .frame(width: 680, height: 486)
        .paper()
        .animation(.snappy, value: m.calPhase)
    }

    private var step: Int {
        switch m.calPhase {
        case .intro, .countdown, .measuring, .failed: return 0
        case .slouchIntro, .slouchCountdown, .slouchMeasuring: return 1
        case .done: return 2
        }
    }

    private var stepper: some View {
        HStack(spacing: 8) {
            ForEach(Array(["Sit tall", "Show your slouch", "Done"].enumerated()), id: \.offset) { i, s in
                HStack(spacing: 6) {
                    Text(i < step ? "✓" : "\(i + 1)").font(Ink.label(9.5))
                        .foregroundStyle(i <= step ? Ink.paper : Ink.inkSoft)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(i <= step ? Ink.ink : Color.clear))
                        .overlay(Circle().strokeBorder(Ink.hairline, lineWidth: 1.2))
                    Caption(text: s, color: i == step ? Ink.ink : Ink.inkSoft)
                }
                if i < 2 { Rectangle().fill(Ink.hairline.opacity(0.3)).frame(width: 28, height: 1) }
            }
        }
    }

    private var title: String {
        switch m.calPhase {
        case .intro: return "Show me your best posture"
        case .countdown: return "Sit tall…"
        case .measuring: return "Hold still…"
        case .slouchIntro: return "Now show me your slouch"
        case .slouchCountdown: return "Slouch like it's 4 pm…"
        case .slouchMeasuring: return "Hold that slouch…"
        case .done: return "Got you!"
        case .failed: return "Hmm, let's try again"
        }
    }

    private var mirror: some View {
        ZStack {
            if showPreview { CameraPreview(session: m.camera.session) } else { Ink.slate.opacity(0.35) }
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                Ellipse().stroke(Ink.cream.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .frame(width: w * 0.3, height: h * 0.44).position(x: w / 2, y: h * 0.38)
            }
            TrackingOverlay(m: m.live)
            overlay
            VStack { Spacer(); HStack { Caption(text: "what the cat sees", color: Ink.cream.opacity(0.85), size: 8); Spacer() } }.padding(10)
        }
        .frame(width: 380, height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .inkCard(radius: 14)
    }

    @ViewBuilder private var overlay: some View {
        switch m.calPhase {
        case .countdown(let n), .slouchCountdown(let n):
            Text("\(n)").font(Ink.display(96)).foregroundStyle(Ink.cream).shadow(color: Ink.graphite.opacity(0.6), radius: 0, x: 3, y: 3)
                .id(n).transition(.scale.combined(with: .opacity))
        case .measuring(let p), .slouchMeasuring(let p):
            ZStack {
                Circle().stroke(Ink.cream.opacity(0.35), lineWidth: 8)
                Circle().trim(from: 0, to: p).stroke(step == 0 ? Ink.spirit : Ink.brass, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 92, height: 92)
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 72)).foregroundStyle(Ink.spirit, Ink.graphite)
        default: EmptyView()
        }
    }

    @ViewBuilder private var side: some View {
        HStack(alignment: .bottom) { Cat(mood: m.mood, size: 84); Spacer(minLength: 0) }
        switch m.calPhase {
        case .intro, .countdown, .measuring:
            VStack(alignment: .leading, spacing: 7) {
                if m.checks.isEmpty { Caption(text: "looking for you…") }
                ForEach(m.checks) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: c.state == .ok ? "checkmark.circle.fill" : (c.state == .warn ? "exclamationmark.circle.fill" : "xmark.circle.fill"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(c.state == .ok ? Ink.spiritDeep : (c.state == .warn ? Ink.brass : Ink.signal))
                        Text(c.text).font(.system(size: 12)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .slouchIntro:
            Text("Slump the way you really do when you're deep in work. I'll learn what *your* slouch looks like and nudge you about two-thirds of the way in.")
                .font(.system(size: 12.5)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
        case .slouchCountdown, .slouchMeasuring:
            Text("Sink into it… shoulders round, head drifts forward. Hold it there.")
                .font(.system(size: 12.5)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
        case .done:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(m.calSummary, id: \.self) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(Ink.brass)
                        Text(s).font(.system(size: 12)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .failed(let why):
            Text(why).font(.system(size: 12.5)).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var action: some View {
        switch m.calPhase {
        case .intro, .failed:
            Button { m.startCountdown() } label: { Label("I'm sitting tall", systemImage: "figure.stand") }
                .buttonStyle(.ink(Ink.ink)).disabled(!m.canStartCalibration).opacity(m.canStartCalibration ? 1 : 0.5)
            Button("Not now") { close() }.buttonStyle(.ink(Ink.card, foreground: Ink.ink, compact: true))
        case .slouchIntro:
            Button { m.startSlouchDemo() } label: { Label("Show my slouch", systemImage: "figure.seated.side.left") }
                .buttonStyle(.ink(Ink.brass, foreground: Ink.graphite))
            Button("Skip, use standard levels") { m.finishCalibration(withDemo: false) }
                .buttonStyle(.ink(Ink.card, foreground: Ink.ink, compact: true))
        case .countdown, .measuring, .slouchCountdown, .slouchMeasuring:
            Caption(text: "measuring from frames in memory only")
        case .done:
            Button { close() } label: { Label("Start watching", systemImage: "eye") }.buttonStyle(.ink(Ink.ink))
        }
    }
}

struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
