import AppKit
import AVFoundation
import Combine
import UserNotifications
import ServiceManagement

/// Where bundled art and voice live. The app uses its own Resources; tools can point elsewhere with --res.
var resourceDir: URL = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")

enum Mode { case running, paused, calibrating }

/// Calibration: sit tall (measured), then optionally show your slouch (measured), then done.
enum CalPhase: Equatable {
    case intro, countdown(Int), measuring(Double)
    case slouchIntro, slouchCountdown(Int), slouchMeasuring(Double)
    case done, failed(String)
}

/// The cat's pose. Each has its own drawing in Resources/cat.
enum Mood: String, CaseIterable {
    case proud, slouch, techNeck, lean, tooClose, happy, asleep, peek
}

extension Issue {
    var mood: Mood {
        switch self { case .slouch: return .slouch; case .techNeck: return .techNeck; case .lean: return .lean; case .tooClose: return .tooClose }
    }
    var shortTitle: String {
        switch self { case .slouch: return "Slouching"; case .techNeck: return "Head forward"; case .lean: return "Leaning"; case .tooClose: return "Too close" }
    }
    var command: String {
        switch self { case .slouch: return "Sit tall"; case .techNeck: return "Chin back"; case .lean: return "Level out"; case .tooClose: return "Lean back" }
    }
}

/// A live framing check shown while calibrating.
struct Check: Identifiable, Equatable {
    enum State { case ok, warn, bad }
    let id: String
    let state: State
    let text: String
}

// MARK: - Voice

/// Plays the bundled cat lines (made once with ElevenLabs, stored in the app). Never repeats the last line.
final class Voice {
    private var lines: [String: [String]] = [:]
    private var last: [String: Int] = [:]
    private var player: AVAudioPlayer?

    init() {
        if let data = try? Data(contentsOf: resourceDir.appendingPathComponent("voice/lines.json")),
           let d = try? JSONDecoder().decode([String: [String]].self, from: data) { lines = d }
    }

    /// Picks a line for the category, plays it if `speak`, and returns its text (without stage directions).
    @discardableResult
    func say(_ category: String, speak: Bool) -> String? {
        guard let options = lines[category], !options.isEmpty else { return nil }
        var i = Int.random(in: 0..<options.count)
        if options.count > 1, i == last[category] { i = (i + 1) % options.count }
        last[category] = i
        if speak {
            let url = resourceDir.appendingPathComponent("voice/\(category)_\(i).m4a")
            player = try? AVAudioPlayer(contentsOf: url)
            player?.volume = 0.9
            player?.play()
        }
        return options[i].replacingOccurrences(of: #"\[[^\]]*\]\s*"#, with: "", options: .regularExpression)
    }
}

// MARK: - Monitor

final class Monitor: ObservableObject {
    let camera = Camera()
    let voice = Voice()
    private let defaults = UserDefaults.standard

    @Published var mode = Mode.paused
    @Published var calPhase = CalPhase.intro
    @Published var checks: [Check] = []
    @Published var live: Metrics?               // latest raw measurement (for the calibration overlay)
    @Published var cameraOn = false
    @Published var pausedUntil: Date?
    @Published var away = true
    @Published var lookingAway = false
    @Published var active = Set<Issue>()
    @Published var scores: [Issue: Double] = [:]
    @Published var reasons: [Issue: String] = [:]
    @Published var shouldersSeen = false
    @Published var alerted = false
    @Published var meter = 0.0
    @Published var uprightSince: Date?
    @Published var clearedAt: Date?
    @Published var leanSign: Double = 1
    @Published var line: String?                // what the cat last said
    @Published var problem: String?

    // Session stats (memory only).
    @Published var uprightSeconds = 0.0
    @Published var driftSeconds = 0.0
    @Published var nudges = 0
    let sessionStart = Date()

    // Settings.
    @Published var delay: Double { didSet { defaults.set(delay, forKey: "delay") } }
    @Published var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: "sensitivity"); tracker?.judge.sensitivity = sensitivity } }
    @Published var voiceOn: Bool { didSet { defaults.set(voiceOn, forKey: "voice") } }
    @Published var bannersOn: Bool { didSet { defaults.set(bannersOn, forKey: "banners") } }
    @Published var logOn: Bool { didSet { defaults.set(logOn, forKey: "log"); logBucket = [:]; logMinuteStart = Date() } }
    @Published var escalate: Bool { didSet { defaults.set(escalate, forKey: "escalate") } }

    // Escalation: 0 = not nagging, 1 = first nudge … 4 = full drama.
    @Published var nagLevel = 0
    @Published var suspectCalibration = false
    private var lastNagAt: Date?
    private var lastClearedAt: Date?
    private var levelAtClear = 0
    private var history: [(Date, Bool)] = []      // per tick: was posture flagged (last 15 min, memory only)
    /// Seconds to wait at each level before nagging again, if you're still slouched.
    private let nagGaps: [Double] = [0, 40, 60, 90, 120]

    var tracker: Tracker?
    private var calGood: [Metrics] = []
    private var calSlouch: [Metrics] = []
    private var pendingProfile: Profile?
    private var calTimer: Timer?
    private var lastSeen: Date?
    private var lastTick = Date()
    private var brightness = 0.5

    let awayAfter = 3.0

    /// The UI hooks these to show and hide the cat's pop-up.
    var onNudge: (() -> Void)?
    var onCleared: (() -> Void)?
    var onCalibrationNeeded: (() -> Void)?

    var profile: Profile? {
        get { defaults.data(forKey: "profile2").flatMap { try? JSONDecoder().decode(Profile.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "profile2") }
    }

    init() {
        delay = defaults.object(forKey: "delay") as? Double ?? 15
        sensitivity = defaults.object(forKey: "sensitivity") as? Double ?? 1
        voiceOn = defaults.object(forKey: "voice") as? Bool ?? true
        bannersOn = defaults.object(forKey: "banners") as? Bool ?? false
        logOn = defaults.bool(forKey: "log")
        escalate = defaults.object(forKey: "escalate") as? Bool ?? true
        if let p = profile { tracker = Tracker(profile: p, sensitivity: sensitivity) }
    }

    func start() {
        camera.onResult = { [weak self] f in self?.handle(f) }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        if tracker != nil { resume() } else { onCalibrationNeeded?() }
    }

    // MARK: derived state

    var mood: Mood {
        switch mode {
        case .paused: return .asleep
        case .calibrating:
            switch calPhase {
            case .done: return .happy
            case .measuring, .countdown: return .proud
            case .slouchIntro, .slouchCountdown, .slouchMeasuring: return .slouch
            default: return .peek
            }
        case .running:
            if away || lookingAway { return .peek }
            if let c = clearedAt, Date().timeIntervalSince(c) < 5, active.isEmpty { return .happy }
            if let worst = worstIssue { return worst.mood }
            return .proud
        }
    }

    var worstIssue: Issue? {
        Issue.allCases.filter { active.contains($0) }.max { (scores[$0] ?? 0) < (scores[$1] ?? 0) }
    }

    /// For the spirit level: worst score, signed (lean goes the way you lean).
    var levelOffset: Double {
        guard mode == .running, !away else { return 0 }
        let (issue, s) = scores.max { $0.value < $1.value }.map { ($0.key, $0.value) } ?? (.slouch, 0)
        let v = max(0, s)
        return issue == .lean ? v * leanSign : v
    }

    var vialState: VialState {
        switch mode {
        case .paused: return .off
        case .calibrating: return .level
        case .running: return away ? .away : (alerted ? .alert : (active.isEmpty ? .level : .drifting))
        }
    }

    var headline: String {
        switch mode {
        case .paused: return pausedUntil == nil ? "Napping" : "Napping till \(DateFormatter.localizedString(from: pausedUntil!, dateStyle: .none, timeStyle: .short))"
        case .calibrating: return "Learning your posture"
        case .running:
            if away { return "Nobody here" }
            if lookingAway { return "Looking away" }
            if let w = worstIssue { return w.shortTitle }
            if let c = clearedAt, Date().timeIntervalSince(c) < 5 { return "Back in level" }
            return "Upright"
        }
    }

    var uprightShare: Double {
        let t = uprightSeconds + driftSeconds
        return t > 30 ? uprightSeconds / t : 1
    }

    var secondsToNudge: Int? {
        guard mode == .running, !away, !active.isEmpty, !alerted else { return nil }
        return max(0, Int((delay - meter).rounded(.up)))
    }

    // MARK: camera control

    private func startCamera() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else {
                    self.problem = "Camera access is off. Allow Purrsture in System Settings › Privacy & Security › Camera."
                    self.mode = .paused
                    return
                }
                self.camera.start { err in
                    if let err { self.problem = "Camera error: \(err.localizedDescription)"; self.mode = .paused }
                    else { self.problem = nil; self.cameraOn = true }
                }
            }
        }
    }

    private func stopCamera() { camera.stop(); cameraOn = false }

    private func resetTracking() {
        tracker?.reset()
        alerted = false; away = true; lookingAway = false; lastSeen = nil; meter = 0
        nagLevel = 0; lastNagAt = nil
        active = []; scores = [:]; reasons = [:]
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["posture"])
    }

    func resume() {
        pausedUntil = nil
        guard tracker != nil else { onCalibrationNeeded?(); return }
        resetTracking()
        mode = .running
        uprightSince = Date()
        startCamera()
    }

    func pause(minutes: Double?) {
        calTimer?.invalidate()
        mode = .paused
        pausedUntil = minutes.map { Date().addingTimeInterval($0 * 60) }
        stopCamera()
        resetTracking()
        onCleared?()
    }

    // MARK: calibration

    func beginCalibrationSession() {
        calTimer?.invalidate()
        mode = .calibrating
        calPhase = .intro
        checks = []
        resetTracking()
        startCamera()
    }

    /// Runs a countdown, then measures for `seconds`, calling `phase` to publish progress, then `finish`.
    private func countdownThenMeasure(count: Int, seconds: Double, countdown: @escaping (Int) -> CalPhase,
                                      measuring: @escaping (Double) -> CalPhase, start: @escaping () -> Void, finish: @escaping () -> Void) {
        calTimer?.invalidate()
        let countdownEnd = Date().addingTimeInterval(Double(count))
        calPhase = countdown(count)
        var started = false
        calTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let now = Date()
            if now < countdownEnd { self.calPhase = countdown(Int(ceil(countdownEnd.timeIntervalSince(now)))); return }
            if !started { started = true; start() }
            let p = now.timeIntervalSince(countdownEnd) / seconds
            if p >= 1 { timer.invalidate(); finish() } else { self.calPhase = measuring(p) }
        }
    }

    func startCountdown() {
        line = voice.say("calStart", speak: voiceOn)
        countdownThenMeasure(count: 4, seconds: 5, countdown: { .countdown($0) }, measuring: { .measuring($0) },
                             start: { [weak self] in self?.calGood = [] }, finish: { [weak self] in self?.finishGood() })
    }

    private func finishGood() {
        let (p, err) = Profile.build(good: calGood, slouch: nil)
        guard let p else {
            calPhase = .failed(err ?? "Something went wrong.")
            line = voice.say("calFail", speak: voiceOn)
            return
        }
        pendingProfile = p
        calPhase = .slouchIntro
    }

    func startSlouchDemo() {
        countdownThenMeasure(count: 3, seconds: 4, countdown: { .slouchCountdown($0) }, measuring: { .slouchMeasuring($0) },
                             start: { [weak self] in self?.calSlouch = [] }, finish: { [weak self] in self?.finishCalibration(withDemo: true) })
    }

    func finishCalibration(withDemo: Bool) {
        calTimer?.invalidate()
        var p = pendingProfile
        if withDemo, let built = Profile.build(good: calGood, slouch: calSlouch).0 { p = built }
        guard let p else { calPhase = .failed("Something went wrong."); return }
        profile = p
        tracker = Tracker(profile: p, sensitivity: sensitivity)
        history = []; suspectCalibration = false; levelAtClear = 0; lastClearedAt = nil
        calPhase = .done
        line = voice.say("calDone", speak: voiceOn)
    }

    var calSummary: [String] { profile?.summary ?? [] }

    /// Leaves the calibration window: start watching if we have a profile, otherwise nap.
    func endCalibrationSession() {
        calTimer?.invalidate()
        if tracker != nil { mode = .running; resetTracking(); uprightSince = Date(); if !cameraOn { startCamera() } }
        else { pause(minutes: nil) }
    }

    /// Live framing advice while calibrating.
    private func updateChecks(_ m: Metrics?) {
        var c: [Check] = []
        let b = brightness
        c.append(b < 0.16 ? Check(id: "light", state: .bad, text: "Too dark — face a lamp or window")
                 : b < 0.27 ? Check(id: "light", state: .warn, text: "A bit dim, more light helps")
                 : b > 0.88 ? Check(id: "light", state: .warn, text: "Very bright — avoid a window behind you")
                 : Check(id: "light", state: .ok, text: "Lighting is good"))
        guard let m else {
            c.append(Check(id: "face", state: .bad, text: "I can't see your face"))
            checks = c
            return
        }
        c.append(m.confidence < 0.45 ? Check(id: "face", state: .warn, text: "Face is unclear — face the screen")
                 : Check(id: "face", state: .ok, text: "Face found"))
        c.append(m.iod > 0.24 ? Check(id: "dist", state: .bad, text: "Too close — sit back a little")
                 : m.iod < 0.06 ? Check(id: "dist", state: .warn, text: "Quite far — come a bit closer")
                 : Check(id: "dist", state: .ok, text: "Good distance"))
        let x = m.eyeX / m.aspect
        c.append(x < 0.3 || x > 0.7 ? Check(id: "centre", state: .warn, text: "Move to the middle of the frame")
                 : m.eyeY < 0.42 ? Check(id: "centre", state: .warn, text: "Tilt the screen up a little")
                 : m.eyeY > 0.85 ? Check(id: "centre", state: .warn, text: "Tilt the screen down a little")
                 : Check(id: "centre", state: .ok, text: "Nicely framed"))
        c.append(abs(m.eyeTilt ?? 0) > 6 ? Check(id: "level", state: .warn, text: "Straighten your head")
                 : Check(id: "level", state: .ok, text: "Head level"))
        c.append(m.shoulderW == nil ? Check(id: "shoulders", state: .warn, text: "Shoulders not in view (optional)")
                 : Check(id: "shoulders", state: .ok, text: "Shoulders in view"))
        checks = c
    }

    var canStartCalibration: Bool {
        cameraOn && checks.contains { $0.id == "face" && $0.state != .bad } && !checks.contains { $0.id == "light" && $0.state == .bad }
    }

    // MARK: per frame

    private func handle(_ f: Frame) {
        guard cameraOn else { return }
        brightness = f.brightness
        if mode == .calibrating {
            live = f.metrics
            updateChecks(f.metrics)
            if let m = f.metrics {
                if case .measuring = calPhase, calGood.count < 200 { calGood.append(m) }
                if case .slouchMeasuring = calPhase, calSlouch.count < 200 { calSlouch.append(m) }
            }
            return
        }
        guard mode == .running, var tr = tracker, let m = f.metrics else { return }
        let now = Date()
        lastSeen = now
        if away { away = false; uprightSince = now }
        tr.frame(m)
        tracker = tr
        lookingAway = tr.lookingAway
        guard !tr.lookingAway, let s = tr.last else { return }
        scores = tr.lastScores.mapValues { $0.0 }
        reasons = tr.lastScores.mapValues { $0.1 }
        shouldersSeen = s.shoulderW != nil && tr.judge.base.shoulderW != nil
        let b = tr.judge.base
        if let t = s.eyeTilt, let bt = b.eyeTilt { leanSign = t - bt >= 0 ? -1 : 1 }
        if active != tr.judge.active {
            if active.isEmpty && !tr.judge.active.isEmpty {} else if tr.judge.active.isEmpty { uprightSince = now }
            active = tr.judge.active
        }
    }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 2)
        lastTick = now
        if mode == .paused, let u = pausedUntil, now >= u { resume(); return }
        guard mode == .running, var tr = tracker else { return }

        if let seen = lastSeen, now.timeIntervalSince(seen) > awayAfter { lastSeen = nil }
        if lastSeen == nil && !away {
            resetTracking()
            onCleared?()
            return
        }
        guard !away else { return }

        let event = tr.advance(dt, delay: delay)
        tracker = tr
        meter = tr.meter
        if !lookingAway {
            if active.isEmpty { uprightSeconds += dt } else { driftSeconds += dt }
            if logOn { for i in active { logBucket[i.rawValue, default: 0] += dt }; if active.isEmpty { logBucket["good", default: 0] += dt } }
        }
        switch event {
        case .nudge(let issue)?:
            // Slumping again soon after sitting up doesn't reset the cat's patience.
            let resume = lastClearedAt.map { now.timeIntervalSince($0) < 180 } ?? false
            nudge(issue, level: resume && escalate ? max(1, levelAtClear) : 1)
        case .cleared?:
            alerted = false
            clearedAt = now
            uprightSince = now
            lastClearedAt = now
            levelAtClear = nagLevel
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["posture"])
            line = voice.say(nagLevel >= 3 ? "relief" : "cleared", speak: voiceOn)
            nagLevel = 0
            onCleared?()
        case nil: break
        }
        // Still slouched after a nudge: nag again, meaner each time (or every 5 minutes if escalation is off).
        if alerted, !active.isEmpty, let last = lastNagAt, let worst = worstIssue {
            let gap = escalate ? nagGaps[min(nagLevel, 4)] : 300
            if now.timeIntervalSince(last) >= gap { nudge(worst, level: escalate ? min(4, nagLevel + 1) : 1) }
        }
        // Nagging almost nonstop for 15 minutes usually means the calibration no longer fits.
        history.append((now, !active.isEmpty))
        history.removeAll { now.timeIntervalSince($0.0) > 900 }
        if let first = history.first, now.timeIntervalSince(first.0) > 720 {
            let bad = Double(history.filter(\.1).count) / Double(history.count)
            suspectCalibration = bad > 0.85 && nudges >= 3
        }
        flushLog(now)
        objectWillChange.send()   // keeps relative times fresh
    }

    private func nudge(_ issue: Issue, level: Int) {
        alerted = true
        nagLevel = level
        lastNagAt = Date()
        nudges += 1
        if logOn { logBucket["reminders", default: 0] += 1 }
        line = voice.say(level <= 1 ? issue.rawValue : "nag\(level)", speak: voiceOn)
        onNudge?()
        if bannersOn {
            let c = UNMutableNotificationContent()
            c.title = issue.command
            c.body = line ?? issue.advice
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "posture", content: c, trigger: nil))
        }
    }

    // MARK: optional local log

    private var logBucket: [String: Double] = [:]
    private var logMinuteStart = Date()

    var logURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Purrsture")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("posture-log.csv")
    }

    private func flushLog(_ now: Date) {
        guard logOn, now.timeIntervalSince(logMinuteStart) >= 60 else { return }
        let url = logURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? "minute_start,good_s,slouch_s,techNeck_s,lean_s,tooClose_s,reminders\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let cols = ["good", "slouch", "techNeck", "lean", "tooClose", "reminders"].map { String(format: "%.0f", logBucket[$0] ?? 0) }
        let line = ([ISO8601DateFormatter().string(from: logMinuteStart)] + cols).joined(separator: ",") + "\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        logBucket = [:]
        logMinuteStart = now
    }

    // MARK: login item

    var openAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    func toggleLogin() {
        do { if openAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { problem = "Couldn't change Open at login: \(error.localizedDescription)" }
        objectWillChange.send()
    }
}
