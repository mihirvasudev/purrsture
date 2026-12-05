// Purrsture engine: measuring posture from frames, a personal calibration profile, judging with hysteresis,
// a leaky "bad posture" timer, the camera, and offline tools (self-test and replay over video files).

import AppKit
import AVFoundation
import Vision

// MARK: - Measurements

/// One frame's posture numbers. x is in aspect units (so x and y share a scale), y grows upwards.
/// Most distances are expressed in inter-pupil distances (IOD), which makes them independent of how far you sit.
struct Metrics: Codable {
    var aspect: Double = 4.0 / 3.0
    var eyeX: Double                 // eye midpoint
    var eyeY: Double
    var iod: Double                  // inter-pupil distance, corrected for head turn
    var faceW: Double
    var faceH: Double
    var confidence: Double = 1       // how sure the face measurement is (landmarks found, face clear)
    var pitch: Double?               // Vision head pitch, degrees
    var yaw: Double?
    var roll: Double?
    var eyeTilt: Double?             // angle of the pupil line, degrees
    var noseDrop: Double?            // vertical eye-line → nose-tip distance / IOD (moves with head nod)
    var shoulderTilt: Double?
    var shoulderW: Double?
    var neckRatio: Double?           // (eye line − shoulder midpoint) height / shoulder width
    var lateral: Double?             // sideways eye-midpoint offset from shoulder midpoint / shoulder width
    var points: [String: [Double]] = [:]   // normalised image points for the on-screen overlay (le, re, nose, ls, rs)
}

let requiredFields: [WritableKeyPath<Metrics, Double>] = [\.aspect, \.eyeX, \.eyeY, \.iod, \.faceW, \.faceH, \.confidence]
let optionalFields: [WritableKeyPath<Metrics, Double?>] = [\.pitch, \.yaw, \.roll, \.eyeTilt, \.noseDrop,
                                                           \.shoulderTilt, \.shoulderW, \.neckRatio, \.lateral]

func median(_ xs: [Double]) -> Double? {
    guard !xs.isEmpty else { return nil }
    let s = xs.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

/// Robust spread: median absolute deviation scaled to match a standard deviation.
func mad(_ xs: [Double]) -> Double {
    guard let m = median(xs) else { return 0 }
    return 1.4826 * (median(xs.map { abs($0 - m) }) ?? 0)
}

/// Field-by-field median; an optional field is kept only if at least half the samples have it.
func medianMetrics(_ samples: [Metrics]) -> Metrics? {
    guard var out = samples.last else { return nil }
    for f in requiredFields { out[keyPath: f] = median(samples.map { $0[keyPath: f] })! }
    for f in optionalFields {
        let v = samples.compactMap { $0[keyPath: f] }
        out[keyPath: f] = v.count * 2 >= samples.count ? median(v) : nil
    }
    return out
}

enum Analyzer {
    static func analyze(_ handler: VNImageRequestHandler, aspect: Double) -> Metrics? {
        let rectReq = VNDetectFaceRectanglesRequest()
        rectReq.revision = VNDetectFaceRectanglesRequestRevision3   // adds pitch/yaw/roll
        let bodyReq = VNDetectHumanBodyPoseRequest()
        do { try handler.perform([rectReq, bodyReq]) } catch { return nil }
        guard let face = (rectReq.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }

        let lmReq = VNDetectFaceLandmarksRequest()
        lmReq.inputFaceObservations = [face]
        try? handler.perform([lmReq])
        let landmarks = lmReq.results?.first?.landmarks

        let bb = face.boundingBox
        let deg = { (n: NSNumber?) -> Double? in n.map { $0.doubleValue * 180 / .pi } }
        // Vision rounds pointsInImage to whole pixels, so ask in a 1000-unit frame and scale back.
        let k = 1000.0
        let size = CGSize(width: aspect * k, height: k)
        func scaled(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint]? {
            guard let p = r?.pointsInImage(imageSize: size), !p.isEmpty else { return nil }
            return p.map { CGPoint(x: $0.x / k, y: $0.y / k) }
        }
        func centre(_ r: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let p = scaled(r) else { return nil }
            return CGPoint(x: p.map(\.x).reduce(0, +) / Double(p.count), y: p.map(\.y).reduce(0, +) / Double(p.count))
        }

        // Body pose, for shoulders (and eyes if landmarks fail).
        func pt(_ o: VNHumanBodyPoseObservation, _ j: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = try? o.recognizedPoint(j), p.confidence > (j == .leftShoulder || j == .rightShoulder ? 0.5 : 0.3) else { return nil }
            return CGPoint(x: Double(p.location.x) * aspect, y: Double(p.location.y))
        }
        let faceC = CGPoint(x: Double(bb.midX) * aspect, y: Double(bb.midY))
        let body = (bodyReq.results ?? []).min { a, b in
            let pa = pt(a, .nose) ?? pt(a, .neck) ?? CGPoint(x: 99, y: 99)
            let pb = pt(b, .nose) ?? pt(b, .neck) ?? CGPoint(x: 99, y: 99)
            return hypot(pa.x - faceC.x, pa.y - faceC.y) < hypot(pb.x - faceC.x, pb.y - faceC.y)
        }

        // Eyes: pupils if we have them, then eye outlines, then body-pose eyes, then a guess from the face box.
        var confidence = Double(landmarks?.confidence ?? 0.5)
        var le = centre(landmarks?.leftPupil) ?? centre(landmarks?.leftEye)
        var re = centre(landmarks?.rightPupil) ?? centre(landmarks?.rightEye)
        if le == nil || re == nil, let body, let a = pt(body, .leftEye), let b = pt(body, .rightEye) { le = a; re = b; confidence = min(confidence, 0.5) }
        if le == nil || re == nil {
            let w = Double(bb.width) * aspect, y = Double(bb.minY + bb.height * 0.62)
            le = CGPoint(x: faceC.x - w * 0.2, y: y); re = CGPoint(x: faceC.x + w * 0.2, y: y); confidence = min(confidence, 0.35)
        }
        let (a, b) = le!.x < re!.x ? (le!, re!) : (re!, le!)
        let yaw = deg(face.yaw)
        let rawIOD = hypot(b.x - a.x, b.y - a.y)
        let iod = rawIOD / max(0.7, cos((yaw ?? 0) * .pi / 180))
        guard iod > 0.005 else { return nil }
        let eye = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)

        var m = Metrics(aspect: aspect, eyeX: eye.x, eyeY: eye.y, iod: iod,
                        faceW: Double(bb.width) * aspect, faceH: Double(bb.height), confidence: confidence,
                        pitch: deg(face.pitch), yaw: yaw, roll: deg(face.roll))
        m.eyeTilt = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
        if let nose = scaled(landmarks?.nose), let tip = nose.min(by: { $0.y < $1.y }) {
            m.noseDrop = (eye.y - tip.y) / iod
            m.points["nose"] = [tip.x / aspect, tip.y]
        }
        m.points["le"] = [a.x / aspect, a.y]
        m.points["re"] = [b.x / aspect, b.y]

        if let body, let l = pt(body, .leftShoulder), let r = pt(body, .rightShoulder) {
            let w = hypot(l.x - r.x, l.y - r.y)
            if w > iod * 1.5 {
                let (sa, sb) = l.x < r.x ? (l, r) : (r, l)
                m.shoulderTilt = atan2(sb.y - sa.y, sb.x - sa.x) * 180 / .pi
                m.shoulderW = w
                let mid = CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2)
                m.neckRatio = (eye.y - mid.y) / w
                m.lateral = (eye.x - mid.x) / w
                m.points["ls"] = [sa.x / aspect, sa.y]
                m.points["rs"] = [sb.x / aspect, sb.y]
            }
        }
        return m
    }

    /// Average brightness (0–1) of the luma plane, sampled sparsely.
    static func brightness(_ pb: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pb) > 0, let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return 0.5 }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0), row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, n = 0
        for y in stride(from: 0, to: h, by: 12) { for x in stride(from: 0, to: w, by: 12) { sum += Int(p[y * row + x]); n += 1 } }
        return n > 0 ? Double(sum) / Double(n) / 255 : 0.5
    }
}

// MARK: - Signals, issues and the personal profile

enum Issue: String, CaseIterable, Codable {
    case slouch, techNeck, lean, tooClose

    var title: String {
        switch self {
        case .slouch: return "Slouching"
        case .techNeck: return "Head forward / tech neck"
        case .lean: return "Leaning to one side"
        case .tooClose: return "Too close to the screen"
        }
    }
    var advice: String {
        switch self {
        case .slouch: return "sit tall, hips back in the chair"
        case .techNeck: return "bring your head back over your shoulders, chin level"
        case .lean: return "centre your weight, shoulders level"
        case .tooClose: return "lean back to arm's length"
        }
    }
}

/// One measurable change from your baseline. Values are positive in the "worse" direction.
enum Signal: String, CaseIterable, Codable {
    case drop, grow, neck, pitch, nose, eyeTilt, shift, shoulderTilt, lateral

    var issue: Issue {
        switch self {
        case .drop: return .slouch
        case .grow: return .tooClose
        case .neck, .pitch, .nose: return .techNeck
        case .eyeTilt, .shift, .shoulderTilt, .lateral: return .lean
        }
    }

    /// Trigger level at Normal sensitivity before personalisation.
    var defaultThreshold: Double {
        switch self {
        case .drop: return 0.9          // eyes physically lower by 0.9 × your eye spacing (~6 cm)
        case .grow: return 0.25         // eye spacing 25% larger: you're ~20% closer
        case .neck: return 0.2          // eye-to-shoulder height 20% shorter
        case .pitch: return 14          // degrees of nod
        case .nose: return 0.14         // eye→nose height change, in eye spacings (a nod)
        case .eyeTilt: return 10        // degrees (only counts together with a sideways shift)
        case .shift: return 1.3         // head moved sideways by 1.3 eye spacings (~8 cm)
        case .shoulderTilt: return 7    // degrees
        case .lateral: return 0.22      // head off-centre by 22% of shoulder width
        }
    }

    /// Signals a slouch demo can personalise (they have a direction).
    static let learnable: [Signal] = [.drop, .grow, .neck, .pitch, .nose]

    func value(_ m: Metrics, _ b: Metrics) -> Double? {
        func both(_ x: Double?, _ y: Double?) -> (Double, Double)? { if let x, let y { return (x, y) }; return nil }
        switch self {
        // Height relative to the camera axis, in eye spacings: a physical distance, so moving nearer or further doesn't fake a drop.
        case .drop: return (b.eyeY - 0.5) / b.iod - (m.eyeY - 0.5) / m.iod
        case .shift: return abs((m.eyeX - m.aspect / 2) / m.iod - (b.eyeX - b.aspect / 2) / b.iod)
        case .grow: return m.iod / b.iod - 1
        case .neck: return both(m.neckRatio, b.neckRatio).flatMap { $0.1 > 0.05 ? 1 - $0.0 / $0.1 : nil }
        case .pitch: return both(m.pitch, b.pitch).map { abs($0.0 - $0.1) }
        case .nose: return both(m.noseDrop, b.noseDrop).map { abs($0.0 - $0.1) }
        case .eyeTilt: return both(m.eyeTilt, b.eyeTilt).map { abs($0.0 - $0.1) }
        case .shoulderTilt: return both(m.shoulderTilt, b.shoulderTilt).map { abs($0.0 - $0.1) }
        case .lateral: return both(m.lateral, b.lateral).map { abs($0.0 - $0.1) }
        }
    }

    func describe(_ v: Double) -> String {
        switch self {
        case .drop: return "head ~\(Int((v * 6.3).rounded())) cm lower"
        case .grow: return "\(Int((v * 100).rounded()))% closer-looking"
        case .neck: return "neck \(Int((v * 100).rounded()))% shorter"
        case .pitch: return "head nodded \(Int(v.rounded()))°"
        case .nose: return "head nodded"
        case .eyeTilt: return "head tilted \(Int(v.rounded()))°"
        case .shoulderTilt: return "shoulders tilted \(Int(v.rounded()))°"
        case .lateral: return "head off-centre"
        case .shift: return "head ~\(Int((v * 6.3).rounded())) cm sideways"
        }
    }
}

/// What calibration learns: your good posture, how much you naturally wobble, and (optionally) what your slouch looks like.
struct Profile: Codable {
    var base: Metrics
    var thresholds: [String: Double]     // per signal, at Normal sensitivity
    var noise: [String: Double]
    var demo: [String: Double]?          // median change during the slouch demo
    var created = Date()

    /// Lowest a learned level may go, as a fraction of the standard one (also applied to older saved profiles).
    static func floorFraction(_ s: Signal) -> Double { s == .drop ? 0.5 : 0.6 }

    func threshold(_ s: Signal) -> Double {
        max(thresholds[s.rawValue] ?? s.defaultThreshold, Self.floorFraction(s) * s.defaultThreshold)
    }

    /// Builds a profile, or explains why the calibration wasn't good enough.
    static func build(good: [Metrics], slouch: [Metrics]?) -> (Profile?, String?) {
        let clean = good.filter { $0.confidence >= 0.45 }
        guard clean.count >= 8, clean.count * 10 >= good.count * 6 else {
            return (nil, "I only got \(clean.count) clear looks at your face. More light in front of you will help.")
        }
        guard let base = medianMetrics(clean) else { return (nil, "Something went wrong measuring you.") }
        var noise: [String: Double] = [:], thr: [String: Double] = [:]
        for s in Signal.allCases {
            let vals = clean.compactMap { s.value($0, base) }
            let n = vals.count >= 6 ? mad(vals) : 0
            noise[s.rawValue] = n
            // Never trigger inside your normal wobble.
            thr[s.rawValue] = min(max(s.defaultThreshold, 4 * n), 2.5 * s.defaultThreshold)
        }
        if (noise[Signal.drop.rawValue] ?? 0) > 0.35 {
            return (nil, "You moved quite a bit while I was measuring. Sit still for those few seconds and try again.")
        }
        var demo: [String: Double]?
        if let slouch, slouch.count >= 5 {
            var d: [String: Double] = [:]
            for s in Signal.learnable {
                guard let v = median(slouch.compactMap { s.value($0, base) }) else { continue }
                d[s.rawValue] = v
                let n = noise[s.rawValue] ?? 0
                // Learn from this signal if your slouch clearly moved it beyond your natural wobble.
                if v >= max(6 * n, 0.4 * s.defaultThreshold) {
                    // Trigger about two-thirds of the way into *your* slouch, within sane bounds.
                    // Nodding to the keyboard is normal, so head-angle levels never go below 60% of standard.
                    let floor = max(4 * n, Profile.floorFraction(s) * s.defaultThreshold)
                    thr[s.rawValue] = min(max(0.65 * v, floor), 1.3 * s.defaultThreshold)
                }
            }
            demo = d
        }
        return (Profile(base: base, thresholds: thr, noise: noise, demo: demo), nil)
    }

    /// Short human summary of what was learned.
    var summary: [String] {
        var out: [String] = []
        if let demo {
            let carried = Signal.learnable.filter { (demo[$0.rawValue] ?? 0) >= max(6 * (noise[$0.rawValue] ?? 0), 0.4 * $0.defaultThreshold) }
            if carried.isEmpty {
                out.append("Your slouch was subtle. I'll use standard levels.")
            } else {
                out.append("Your slouch shows up as: " + carried.map { $0.describe(demo[$0.rawValue]!) }.joined(separator: ", ") + ".")
                out.append("I'll nudge about two-thirds of the way into it.")
            }
        } else {
            out.append("Using standard levels (no slouch demo).")
        }
        let wobbly = Signal.allCases.filter { 4 * (noise[$0.rawValue] ?? 0) > $0.defaultThreshold }
        if !wobbly.isEmpty { out.append("You move a lot naturally, so I loosened: " + wobbly.map(\.rawValue).joined(separator: ", ") + ".") }
        out.append(base.shoulderW == nil ? "Shoulders weren't in view: leaning and neck use your head only." : "Shoulders in view: all checks active.")
        return out
    }
}

// MARK: - Judging

struct Judge {
    var profile: Profile
    var sensitivity: Double = 1.0     // < 1 is stricter, > 1 more forgiving
    var active = Set<Issue>()
    static let exitFraction = 0.55    // an issue clears only below 55% of its trigger level

    var base: Metrics { profile.base }

    /// Per issue: score (1.0 = trigger at this sensitivity) and the signal that drove it.
    func scores(_ m: Metrics) -> [Issue: (Double, String)] {
        var out: [Issue: (Double, String)] = [:]
        for i in Issue.allCases { out[i] = (0, "") }
        var vals: [Signal: Double] = [:]
        for s in Signal.allCases { if let v = s.value(m, base) { vals[s] = v } }
        for (s, v) in vals where s != .shift {
            var score = v / (profile.threshold(s) * sensitivity)
            // A head tilt alone is just a head tilt; leaning means the head also travels sideways.
            if s == .eyeTilt {
                let shift = (vals[.shift] ?? 0) / (profile.threshold(.shift) * sensitivity)
                score = (score * max(0, shift)).squareRoot()
            }
            // A nod alone (looking down at the keyboard) counts for less unless the head also moved down or forward.
            // A nod is tech neck only if the head also travelled down or towards the screen;
            // looking down at the keyboard on its own doesn't count.
            if s == .pitch || s == .nose {
                let forward = max(0, (vals[.drop] ?? 0) / (profile.threshold(.drop) * sensitivity),
                                  (vals[.grow] ?? 0) / (profile.threshold(.grow) * sensitivity))
                score = (score * min(1.5, forward / 0.5)).squareRoot()
            }
            if score > out[s.issue]!.0 { out[s.issue] = (score, s.describe(v)) }
        }
        return out
    }

    mutating func update(_ m: Metrics) -> [Issue: (Double, String)] {
        let sc = scores(m)
        for (issue, (s, _)) in sc {
            if active.contains(issue) { if s < Self.exitFraction { active.remove(issue) } }
            else if s >= 1 { active.insert(issue) }
        }
        return sc
    }
}

/// Median of the last few frames (kills one-frame glitches), then light exponential smoothing.
struct Smoother {
    var window: [Metrics] = []
    var cur: Metrics?
    let size = 5
    let a = 0.45

    mutating func add(_ m: Metrics) -> Metrics {
        window.append(m)
        if window.count > size { window.removeFirst() }
        let med = medianMetrics(window)!
        guard var c = cur else { cur = med; return med }
        for f in requiredFields { c[keyPath: f] += a * (med[keyPath: f] - c[keyPath: f]) }
        for f in optionalFields {
            if let n = med[keyPath: f] { c[keyPath: f] = c[keyPath: f].map { $0 + a * (n - $0) } ?? n } else { c[keyPath: f] = nil }
        }
        c.points = m.points
        cur = c
        return c
    }
}

/// The whole per-frame pipeline, shared by the app and the replay tool.
struct Tracker {
    var judge: Judge
    var smoother = Smoother()
    var meter = 0.0             // seconds of accumulated bad posture; drains twice as fast when you're good
    var alerted = false
    var goodFor = 0.0
    var lookingAway = false
    var last: Metrics?
    var lastScores: [Issue: (Double, String)] = [:]

    enum Event { case nudge(Issue), cleared }

    init(profile: Profile, sensitivity: Double) { judge = Judge(profile: profile, sensitivity: sensitivity) }

    /// Frames where you're looking well away (second screen, phone) or the face is unclear are skipped, not judged.
    static func usable(_ m: Metrics, base: Metrics) -> Bool {
        guard m.confidence >= 0.45 else { return false }
        if let y = m.yaw, let b = base.yaw, abs(y - b) > 28 { return false }
        if let p = m.pitch, let b = base.pitch, abs(p - b) > 24 { return false }   // looking down at a phone or keyboard
        return true
    }

    mutating func frame(_ raw: Metrics) {
        lookingAway = !Self.usable(raw, base: judge.base)
        guard !lookingAway else { return }
        var raw = raw
        // Half-visible shoulders make body pose guess wildly. Keep them only if they're the same width,
        // relative to your eye spacing, as when you calibrated.
        if let sw = raw.shoulderW, let bw = judge.base.shoulderW, abs((sw / raw.iod) / (bw / judge.base.iod) - 1) > 0.25 {
            raw.shoulderW = nil; raw.shoulderTilt = nil; raw.neckRatio = nil; raw.lateral = nil
            raw.points["ls"] = nil; raw.points["rs"] = nil
        }
        let s = smoother.add(raw)
        last = s
        lastScores = judge.update(s)
    }

    var worst: Issue? { Issue.allCases.filter { judge.active.contains($0) }.max { (lastScores[$0]?.0 ?? 0) < (lastScores[$1]?.0 ?? 0) } }

    /// Advances the clock. Returns an event when it's time to nudge or the nudge has cleared.
    mutating func advance(_ dt: Double, delay: Double, clearAfter: Double = 2) -> Event? {
        if lookingAway { return nil }
        if judge.active.isEmpty {
            meter = max(0, meter - 2 * dt)
            goodFor += dt
            if alerted && goodFor >= clearAfter { alerted = false; meter = 0; return .cleared }
        } else {
            goodFor = 0
            meter += dt
            if !alerted && meter >= delay, let w = worst { alerted = true; return .nudge(w) }
        }
        return nil
    }

    mutating func reset() { smoother = Smoother(); meter = 0; alerted = false; goodFor = 0; judge.active = []; lastScores = [:]; last = nil }
}

// MARK: - Camera

struct Frame {
    var metrics: Metrics?
    var brightness: Double
}

final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "purrsture.camera", qos: .utility)
    private var configured = false
    private var last = 0.0
    var interval = 1.0 / 3.0            // seconds between analysed frames
    var onResult: ((Frame) -> Void)?

    private func configure() throws {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                ?? AVCaptureDevice.default(for: .video) else {
            session.commitConfiguration()
            throw NSError(domain: "Purrsture", code: 1, userInfo: [NSLocalizedDescriptionKey: "No camera found"])
        }
        let input = try AVCaptureDeviceInput(device: dev)
        if session.canAddInput(input) { session.addInput(input) }
        let out = AVCaptureVideoDataOutput()
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        session.commitConfiguration()
        if (try? dev.lockForConfiguration()) != nil {
            if let range = dev.activeFormat.videoSupportedFrameRateRanges.first {
                let fps = max(range.minFrameRate, min(10, range.maxFrameRate))
                let d = CMTime(value: 1000, timescale: CMTimeScale(fps * 1000))
                dev.activeVideoMinFrameDuration = d
                dev.activeVideoMaxFrameDuration = d
            }
            dev.unlockForConfiguration()
        }
        configured = true
    }

    func start(_ done: @escaping (Error?) -> Void) {
        queue.async {
            do {
                if !self.configured { try self.configure() }
                if !self.session.isRunning { self.session.startRunning() }
                DispatchQueue.main.async { done(nil) }
            } catch { DispatchQueue.main.async { done(error) } }
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - last >= interval, let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        last = now
        let aspect = Double(CVPixelBufferGetWidth(pb)) / Double(CVPixelBufferGetHeight(pb))
        let f = autoreleasepool {
            Frame(metrics: Analyzer.analyze(VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up), aspect: aspect),
                  brightness: Analyzer.brightness(pb))
        }
        // The pixel buffer is dropped here; frames are never stored.
        DispatchQueue.main.async { self.onResult?(f) }
    }
}

// MARK: - Offline tools: self-test on stills, replay over video

func cgImage(_ path: String) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

/// Re-renders an image as a 640×480-style webcam frame, optionally moved/zoomed/rotated to fake a posture change.
func transformed(_ img: CGImage, dy: Double = 0, scale: Double = 1, rotateDeg: Double = 0, crop: CGRect? = nil, width: Int? = nil) -> CGImage {
    // Rotation pivots well below the frame, like a body leaning from the hips.
    var src = img
    if let crop {
        let r = CGRect(x: crop.minX * Double(img.width), y: crop.minY * Double(img.height), width: crop.width * Double(img.width), height: crop.height * Double(img.height))
        src = img.cropping(to: r.integral) ?? img
    }
    let w = width ?? src.width
    let h = Int(Double(w) * Double(src.height) / Double(src.width))
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.translateBy(x: Double(w) / 2, y: Double(h) / 2 - dy * Double(h))
    ctx.translateBy(x: 0, y: -1.2 * Double(h))
    ctx.rotate(by: rotateDeg * .pi / 180)
    ctx.translateBy(x: 0, y: 1.2 * Double(h))
    ctx.scaleBy(x: scale, y: scale)
    ctx.interpolationQuality = .medium
    ctx.draw(src, in: CGRect(x: -Double(w) / 2, y: -Double(h) / 2, width: Double(w), height: Double(h)))
    return ctx.makeImage()!
}

func measure(_ img: CGImage) -> Metrics? {
    Analyzer.analyze(VNImageRequestHandler(cgImage: img, orientation: .up), aspect: Double(img.width) / Double(img.height))
}

func selfTest(_ paths: [String]) -> Int32 {
    var failures = 0
    for path in paths {
        guard let img = cgImage(path), let base = measure(img) else { print("\(path): no face found"); failures += 1; continue }
        let profile = Profile.build(good: Array(repeating: base, count: 10), slouch: nil).0!
        print("\n\(path)")
        print(String(format: "  baseline: eyes (%.2f, %.2f) iod %.3f conf %.2f, pitch %@, nose %@, shoulders %@", base.eyeX, base.eyeY, base.iod, base.confidence,
                     base.pitch.map { String(format: "%.0f°", $0) } ?? "–", base.noseDrop.map { String(format: "%.2f", $0) } ?? "–",
                     base.shoulderW == nil ? "not seen" : String(format: "tilt %.0f°", base.shoulderTilt!)))
        let cases: [(String, CGImage, Set<Issue>)] = [
            ("unchanged", img, []),
            ("head dropped 12% of frame", transformed(img, dy: 0.12), [.slouch]),
            ("moved 45% closer", transformed(img, scale: 1.45), [.tooClose]),
            ("leaned 9° from the hips", transformed(img, rotateDeg: 9), [.lean]),
        ]
        for (name, im, expect) in cases {
            guard let m = measure(im) else { print("  \(name): no face"); failures += 1; continue }
            var j = Judge(profile: profile)
            let sc = j.update(m)
            let ok = expect.isSubset(of: j.active) && (expect.isEmpty ? j.active.isEmpty : true)
            if !ok { failures += 1 }
            let detail = Issue.allCases.map { "\($0.rawValue) \(String(format: "%.2f", sc[$0]?.0 ?? 0))" }.joined(separator: ", ")
            print("  \(ok ? "PASS" : "FAIL") \(name): flagged \(j.active.map(\.rawValue).sorted()) [\(detail)]")
        }
    }
    print(failures == 0 ? "\nALL PASS" : "\n\(failures) FAILURE(S)")
    return failures == 0 ? 0 : 1
}

/// Runs the real pipeline over a video at 3 fps, as if it were the webcam.
/// Calibrates on the first 4 s; optional fake slouch demo; optional fake bad posture from `synthAt` seconds on.
/// Usage: --replay FILE [--crop x,y,w,h] [--demo] [--synth slouch|forward|lean|close] [--at SECONDS]
func replay(_ args: [String]) -> Int32 {
    func opt(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    guard let path = opt("--replay") else { return 2 }
    let crop = opt("--crop").map { s -> CGRect in let v = s.split(separator: ",").compactMap { Double($0) }; return CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) }
    let synth = opt("--synth")
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
    gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
    let dur = CMTimeGetSeconds(asset.duration)
    let synthAt = opt("--at").flatMap(Double.init) ?? dur * 0.5
    let step = 1.0 / 3.0

    func frameAt(_ t: Double, fake: (Double, Double, Double)? = nil) -> Metrics? {
        guard let img = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) else { return nil }
        let (dy, sc, rot) = fake ?? (0, 1, 0)
        return measure(transformed(img, dy: dy, scale: sc, rotateDeg: rot, crop: crop, width: 640))
    }
    func fakeFor(_ kind: String, _ k: Double) -> (Double, Double, Double) {
        switch kind {
        case "slouch": return (0.10 * k, 1 + 0.06 * k, 0)
        case "forward": return (0.06 * k, 1 + 0.12 * k, 0)
        case "lean": return (0, 1, 8 * k)
        default: return (0, 1 + 0.4 * k, 0)   // close
        }
    }

    var good: [Metrics] = []
    var t = 0.0
    while t < 4 { if let m = frameAt(t) { good.append(m) }; t += step }
    var demo: [Metrics]?
    if args.contains("--demo") {
        demo = []
        var u = 4.0
        while u < 7 { if let m = frameAt(u, fake: fakeFor(synth ?? "slouch", 1)) { demo!.append(m) }; u += step }
        t = 7
    }
    let (p, err) = Profile.build(good: good, slouch: demo)
    guard let profile = p else { print("calibration failed: \(err ?? "?")"); return 1 }
    print("calibration: \(good.count) frames")
    print("  noise:      " + Signal.allCases.map { String(format: "%@ %.3f", $0.rawValue, profile.noise[$0.rawValue] ?? 0) }.joined(separator: "  "))
    print("  thresholds: " + Signal.allCases.map { String(format: "%@ %.3f", $0.rawValue, profile.threshold($0)) }.joined(separator: "  "))
    profile.summary.forEach { print("  · \($0)") }

    var tr = Tracker(profile: profile, sensitivity: 1)
    var activeTime: [Issue: Double] = [:], judged = 0.0, skipped = 0.0, missing = 0.0
    var nudges: [(Double, Issue)] = [], firstActive: Double?, firstNudge: Double?
    while t < dur {
        let inSynth = synth != nil && t >= synthAt
        let k = inSynth ? min(1, (t - synthAt) / 2) : 0
        if let m = frameAt(t, fake: inSynth ? fakeFor(synth!, k) : nil) {
            tr.frame(m)
            if args.contains("--trace"), Int((t * 3).rounded()) % 6 == 0, let s = tr.last {
                let v = Signal.allCases.map { sig in sig.value(s, profile.base).map { String(format: "%@ %5.2f", sig.rawValue, $0) } ?? "\(sig.rawValue)   – " }
                print(String(format: "%5.0fs ", t) + v.joined(separator: " ") + String(format: "  conf %.2f yaw %.0f", s.confidence, s.yaw ?? 0) + "  \(tr.judge.active.map(\.rawValue).sorted())")
            }
            if tr.lookingAway { skipped += step } else {
                judged += step
                for i in tr.judge.active { activeTime[i, default: 0] += step }
                if inSynth, firstActive == nil, !tr.judge.active.isEmpty { firstActive = t - synthAt }
            }
        } else { missing += step }
        if case .nudge(let i) = tr.advance(step, delay: 15) {
            nudges.append((t, i))
            if inSynth, firstNudge == nil { firstNudge = t - synthAt }
        }
        t += step
    }
    let falseNudges = nudges.filter { synth == nil || $0.0 < synthAt }
    print(String(format: "judged %.0fs, skipped (looking away/unclear) %.0fs, no face %.0fs", judged, skipped, missing))
    print("time flagged (" + (synth == nil ? "whole video" : "incl. fake part") + "): " +
          Issue.allCases.map { String(format: "%@ %.0f%%", $0.rawValue, 100 * (activeTime[$0] ?? 0) / max(1, judged)) }.joined(separator: "  "))
    print("nudges: \(nudges.map { String(format: "%.0fs %@", $0.0, $0.1.rawValue) })")
    print("FALSE NUDGES (before any fake bad posture): \(falseNudges.count)")
    if let synth {
        print(String(format: "fake %@ from %.0fs: first flagged after %@, nudge after %@", synth, synthAt,
                     firstActive.map { String(format: "%.1fs", $0) } ?? "never", firstNudge.map { String(format: "%.1fs", $0) } ?? "never"))
    }
    return 0
}
