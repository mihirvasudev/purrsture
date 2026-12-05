// Purrsture: a private, on-device posture cat for the macOS menu bar.
// Apple Vision (built into macOS) reads a few camera frames per second; nothing leaves the Mac.

import AppKit
import Combine
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate {
    let monitor = Monitor()
    var item: NSStatusItem!
    let popover = NSPopover()
    var nudgePanel: NSPanel!
    var calWindow: NSWindow?
    var bag = Set<AnyCancellable>()
    var nudgeDismissed = false
    var hideWork: DispatchWorkItem?

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        updateGlyph()

        popover.behavior = .transient
        popover.animates = true
        let host = NSHostingController(rootView: PopoverView(m: monitor, openCalibration: { [weak self] in
            self?.popover.performClose(nil); self?.openCalibration()
        }, quit: { NSApp.terminate(nil) }))
        host.sizingOptions = [.preferredContentSize]   // the popover follows the content's (capped) height
        popover.contentViewController = host

        nudgePanel = makeNudgePanel()

        monitor.onNudge = { [weak self] in self?.showNudge() }
        monitor.onCleared = { [weak self] in self?.afterClear() }
        monitor.onCalibrationNeeded = { [weak self] in self?.openCalibration() }
        monitor.objectWillChange
            .receive(on: RunLoop.main)
            .throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.updateGlyph() }
            .store(in: &bag)

        let un = UNUserNotificationCenter.current()
        un.delegate = self
        un.requestAuthorization(options: [.alert]) { _, _ in }
        monitor.start()
    }

    func applicationWillTerminate(_ n: Notification) { monitor.pause(minutes: nil) }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) { h([.banner, .list]) }

    // MARK: menu bar

    func updateGlyph() {
        guard let b = item.button else { return }
        b.image = MenuGlyph.image(offset: monitor.levelOffset, state: monitor.vialState)
        b.toolTip = "Purrsture — \(monitor.headline)" + (monitor.cameraOn ? " · camera on" : " · camera off")
    }

    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil); return }
        guard let b = item.button else { return }
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: the cat's pop-up, bottom-right, clear of notifications

    func makeNudgePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 190), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: NudgeView(m: monitor, dismiss: { [weak self] in
            self?.nudgeDismissed = true; self?.hideNudge()
        }, openCalibration: { [weak self] in self?.openCalibration() }))
        host.frame = p.contentRect(forFrameRect: p.frame)
        p.contentView = host
        return p
    }

    private func nudgeFrame(raised: Bool) -> NSRect {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSRect(x: vf.maxX - 400 - 6, y: vf.minY + (raised ? 2 : -60), width: 400, height: 190)
    }

    func showNudge() {
        hideWork?.cancel()
        nudgeDismissed = false
        if !nudgePanel.isVisible {
            nudgePanel.setFrame(nudgeFrame(raised: false), display: false)
            nudgePanel.alphaValue = 0
            nudgePanel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.35
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.3, 0.4, 1)
            nudgePanel.animator().setFrame(nudgeFrame(raised: true), display: true)
            nudgePanel.animator().alphaValue = 1
        }
    }

    func hideNudge() {
        hideWork?.cancel()
        guard nudgePanel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.25
            nudgePanel.animator().setFrame(nudgeFrame(raised: false), display: true)
            nudgePanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in self?.nudgePanel.orderOut(nil) })
    }

    /// Posture fixed: let the happy cat say its line, then slide away. Away or paused: just go.
    func afterClear() {
        if monitor.mood == .happy, !nudgeDismissed {
            if !nudgePanel.isVisible { showNudge() }
            let w = DispatchWorkItem { [weak self] in self?.hideNudge() }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
        } else {
            hideNudge()
        }
    }

    // MARK: calibration

    func openCalibration() {
        hideNudge()
        monitor.beginCalibrationSession()
        if calWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: CalibrationView(m: monitor, close: { [weak self] in self?.calWindow?.close() }))
            calWindow = w
        }
        calWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        calWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === calWindow { monitor.endCalibrationSession() }
    }
}

// MARK: - Snapshots (design checks without a camera): renders every screen to PNGs

func snapshots(_ folder: String) {
    MainActor.assumeIsolated {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let m = Monitor()
        func save<V: View>(_ name: String, _ view: V) {
            for (suffix, look) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua)] {
                NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                    let r = ImageRenderer(content: view.environment(\.colorScheme, suffix.isEmpty ? .light : .dark))
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: "\(folder)/\(name)\(suffix).png"))
                    }
                }
            }
        }
        let now = Date()
        m.mode = .running; m.away = false; m.cameraOn = true; m.uprightSince = now.addingTimeInterval(-760)
        m.uprightSeconds = 3100; m.driftSeconds = 520; m.nudges = 3
        m.scores = [.slouch: 0.22, .techNeck: 0.35, .lean: 0.1, .tooClose: 0.05]
        save("popover-upright", PopoverView(m: m, openCalibration: {}, quit: {}, scrolls: false))

        m.scores = [.slouch: 1.18, .techNeck: 0.62, .lean: 0.2, .tooClose: 0.4]; m.active = [.slouch]; m.meter = 9
        save("popover-drifting", PopoverView(m: m, openCalibration: {}, quit: {}, scrolls: false))

        m.alerted = true; m.line = "You're melting! Sit up before you turn into a puddle."
        save("popover-alert", PopoverView(m: m, openCalibration: {}, quit: {}, scrolls: false))
        save("nudge-slouch", NudgeView(m: m, dismiss: {}).background(Color.gray.opacity(0.3)))
        m.active = [.techNeck]; m.scores[.techNeck] = 1.3; m.scores[.slouch] = 0.3; m.line = "Turtle mode detected. Retract the head, please."
        save("nudge-techneck", NudgeView(m: m, dismiss: {}).background(Color.gray.opacity(0.3)))

        m.nagLevel = 3; m.line = "I've seen wet noodles with better posture."
        save("nudge-level3", NudgeView(m: m, dismiss: {}).background(Color.gray.opacity(0.3)))
        m.nagLevel = 4; m.suspectCalibration = true; m.line = "Final warning. After this, I knock your coffee off the desk."
        save("nudge-level4", NudgeView(m: m, dismiss: {}).background(Color.gray.opacity(0.3)))
        save("popover-suspect", PopoverView(m: m, openCalibration: {}, quit: {}, scrolls: false))
        m.suspectCalibration = false; m.nagLevel = 0
        m.active = []; m.alerted = false; m.clearedAt = now; m.line = "Much better. Look at you, all tall."
        m.scores = [.slouch: 0.1, .techNeck: 0.2, .lean: 0.1, .tooClose: 0.0]
        save("nudge-cleared", NudgeView(m: m, dismiss: {}).background(Color.gray.opacity(0.3)))

        m.clearedAt = nil; m.mode = .paused; m.cameraOn = false
        save("popover-paused", PopoverView(m: m, openCalibration: {}, quit: {}, scrolls: false))

        m.mode = .calibrating; m.cameraOn = true
        var fake = Metrics(eyeX: 0.68, eyeY: 0.66, iod: 0.13, faceW: 0.3, faceH: 0.4, eyeTilt: 2, shoulderW: 0.6)
        fake.points = ["le": [0.46, 0.67], "re": [0.56, 0.665], "nose": [0.51, 0.6], "ls": [0.3, 0.3], "rs": [0.72, 0.31]]
        m.live = fake
        m.checks = [Check(id: "light", state: .ok, text: "Lighting is good"), Check(id: "face", state: .ok, text: "Face found"),
                    Check(id: "dist", state: .ok, text: "Good distance"), Check(id: "centre", state: .warn, text: "Tilt the screen up a little"),
                    Check(id: "level", state: .ok, text: "Head level"), Check(id: "shoulders", state: .ok, text: "Shoulders in view")]
        if let p = Profile.build(good: Array(repeating: fake, count: 12), slouch: Array(repeating: { var s = fake; s.eyeY -= 0.16; s.iod = 0.145; return s }(), count: 8)).0 { m.profile = p }
        for (name, phase) in [("intro", CalPhase.intro), ("countdown", .countdown(3)), ("slouch", .slouchIntro), ("slouch-measuring", .slouchMeasuring(0.4)), ("done", .done), ("failed", .failed("You moved quite a bit while I was measuring. Sit still for those few seconds and try again."))] {
            m.calPhase = phase
            save("calibration-\(name)", CalibrationView(m: m, showPreview: false, close: {}))
        }

        // Menu-bar glyphs, in every state, on light and dark bars.
        let states: [(VialState, Double)] = [(.level, 0), (.drifting, 0.8), (.alert, 1.2), (.away, 0), (.off, 0)]
        save("menubar", HStack(spacing: 14) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                Image(nsImage: MenuGlyph.image(offset: s.1, state: s.0)).renderingMode(.template).resizable().frame(width: 44, height: 36)
            }
        }.foregroundStyle(Color.primary).padding(10).background(Color(nsColor: .windowBackgroundColor)))
    }
}

// MARK: - Entry

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--res"), i + 1 < args.count { resourceDir = URL(fileURLWithPath: args[i + 1]) }
if let i = args.firstIndex(of: "--selftest") {
    exit(selfTest(Array(args[(i + 1)...]).filter { !$0.hasPrefix("--") }))
}
if args.contains("--replay") { exit(replay(args)) }
if let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count {
    _ = NSApplication.shared
    snapshots(args[i + 1])
    exit(0)
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
