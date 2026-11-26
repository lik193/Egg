import Foundation

public enum GestureKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case nod
    case doubleNod
    case shake
    case doubleShake
    case lookLeft
    case lookRight
    case lookUp
    case lookDown
    case tiltLeft
    case tiltRight
    case tiltLeftHold
    case tiltRightHold
    case leanForward
    case leanBack
    case rollLeft
    case rollRight

    // Keep the legacy raw values decodable so stored bindings can be migrated.
    public static let allCases: [Self] = [
        .nod, .shake, .lookLeft, .lookRight, .lookUp, .lookDown,
        .tiltLeft, .tiltRight, .tiltLeftHold, .tiltRightHold,
        .leanForward, .leanBack, .rollLeft, .rollRight
    ]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nod: return "Nod"
        case .doubleNod: return "Double nod"
        case .shake: return "Shake"
        case .doubleShake: return "Double shake"
        case .lookLeft: return "Look left"
        case .lookRight: return "Look right"
        case .lookUp: return "Look up"
        case .lookDown: return "Look down"
        case .tiltLeft: return "Tilt left"
        case .tiltRight: return "Tilt right"
        case .tiltLeftHold: return "Hold tilt left"
        case .tiltRightHold: return "Hold tilt right"
        case .leanForward: return "Lean forward"
        case .leanBack: return "Lean back"
        case .rollLeft: return "Roll left"
        case .rollRight: return "Roll right"
        }
    }

    public var hint: String {
        switch self {
        case .nod: return "Dip your chin once, then return."
        case .doubleNod: return "Two quick nods."
        case .shake: return "Sweep quickly from one side of center to the other."
        case .doubleShake: return "Two quick shakes."
        case .lookLeft: return "Glance left and return."
        case .lookRight: return "Glance right and return."
        case .lookUp: return "Look up and briefly hold before returning."
        case .lookDown: return "Look down and briefly hold before returning."
        case .tiltLeft: return "Ear toward left shoulder, then return."
        case .tiltRight: return "Ear toward right shoulder, then return."
        case .tiltLeftHold: return "Hold left ear tilt ~0.5s."
        case .tiltRightHold: return "Hold right ear tilt ~0.5s."
        case .leanForward: return "Lean your head forward, then sit up."
        case .leanBack: return "Tip your head back, then return."
        case .rollLeft: return "Roll your head left."
        case .rollRight: return "Roll your head right."
        }
    }
}

public struct GestureEvent: Sendable, Identifiable {
    public var id = UUID()
    public var kind: GestureKind
    public var time: TimeInterval
    public var hostTime: Date
    public var confidence: Double
    public var magnitudeDeg: Double
    /// True when emitted repeatedly during an ongoing hold gesture.
    public var repeated: Bool = false

    public init(kind: GestureKind, time: TimeInterval, hostTime: Date, confidence: Double, magnitudeDeg: Double, repeated: Bool = false) {
        self.kind = kind
        self.time = time
        self.hostTime = hostTime
        self.confidence = confidence
        self.magnitudeDeg = magnitudeDeg
        self.repeated = repeated
    }
}

public struct GestureConfig: Codable, Equatable, Sendable {
    public var enabled = true
    public var cooldown: Double = 0.60
    public var minQuality: Double = 0.32
    /// 0...1 — higher fires on smaller motions.
    public var sensitivity: Double = 0.62
    public var holdDuration: Double = 0.55
    /// While a hold gesture is maintained, re-emit it at this interval (seconds).
    /// Stepping actions (volume/brightness) respond to repeats; one-shots ignore them.
    public var holdRepeatInterval: Double = 0.35
    public var rejectWalkAccel: Double = 0.58
    public var restCutoff: Double = 0.22

    public enum CodingKeys: String, CodingKey {
        case enabled, cooldown, minQuality, sensitivity, holdDuration
        case holdRepeatInterval, rejectWalkAccel, restCutoff
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        cooldown = try c.decodeIfPresent(Double.self, forKey: .cooldown) ?? 0.60
        minQuality = try c.decodeIfPresent(Double.self, forKey: .minQuality) ?? 0.32
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? 0.62
        holdDuration = try c.decodeIfPresent(Double.self, forKey: .holdDuration) ?? 0.55
        holdRepeatInterval = try c.decodeIfPresent(Double.self, forKey: .holdRepeatInterval) ?? 0.35
        rejectWalkAccel = try c.decodeIfPresent(Double.self, forKey: .rejectWalkAccel) ?? 0.58
        restCutoff = try c.decodeIfPresent(Double.self, forKey: .restCutoff) ?? 0.22
    }
}

/// Detects discrete head gestures from a calibrated `HeadPose` stream.
///
/// Absolute pose is *not* used as the rest position. A slow rest tracker
/// follows the user, so a slouch doesn't look like a permanent nod. Gestures
/// are excursions that return (flicks) or held offsets (holds).
public final class GestureEngine: @unchecked Sendable {
    public var config = GestureConfig()
    public var onGesture: ((GestureEvent) -> Void)?
    /// Restrict recognition to assigned gestures. Nil recognizes every supported gesture.
    public var activeKinds: Set<GestureKind>? {
        didSet { if activeKinds != oldValue { reset() } }
    }

    private struct Excursion {
        var dir = 0
        var extremum = 0.0
        var started = 0.0
    }

    private var restYaw = 0.0
    private var restPitch = 0.0
    private var restRoll = 0.0
    private var restFlex = 0.0
    private var restSeeded = false

    private var yawF = Excursion()
    private var yawReturnedAt: TimeInterval?
    private var yawNeedsCenter = false
    private var yawSettledAt: TimeInterval?
    private var pitchF = Excursion()
    private var pitchHeldAt: TimeInterval?
    private var pitchNeedsCenter = false
    private var pitchFlexPeak = 0.0
    private var rollF = Excursion()
    private var rollNeedsCenter = false
    private var rollSettledAt: TimeInterval?

    private var holdRollDir = 0
    private var holdRollSince: TimeInterval?
    private var holdRollFired = false
    private var holdRepeatAt: TimeInterval = 0

    private var lastFire: [GestureKind: TimeInterval] = [:]
    private var lastAny: TimeInterval = -1e9
    private var lastT: TimeInterval?
    private var lastEar: SensorEar?

    public init() {}

    public func reset() {
        restSeeded = false
        yawF = Excursion(); pitchF = Excursion(); rollF = Excursion()
        yawReturnedAt = nil; yawNeedsCenter = false; yawSettledAt = nil
        pitchHeldAt = nil; pitchNeedsCenter = false; pitchFlexPeak = 0
        rollNeedsCenter = false; rollSettledAt = nil
        holdRollDir = 0; holdRollSince = nil; holdRollFired = false
        lastFire.removeAll(); lastAny = -1e9
        lastT = nil
        lastEar = nil
    }

    public func process(_ pose: HeadPose) {
        guard config.enabled, pose.calibrated else { return }
        guard pose.quality >= config.minQuality else { return }
        if pose.accelMag > config.rejectWalkAccel, pose.gyroMag > 3.2 { return }

        let t = pose.time
        if let lastT, t <= lastT || t - lastT > 0.45 { reset() }
        if let lastEar, lastEar != pose.ear, pose.ear != .unknown, lastEar != .unknown { reset() }
        let dt = max(1e-3, t - (lastT ?? (t - 0.04)))
        lastT = t
        lastEar = pose.ear

        // Adapt to a new sitting position when the head is quiet.
        let quiet = pose.gyroMag < 0.55
        let restAlpha = 1 - exp(-dt * (quiet ? config.restCutoff : config.restCutoff * 0.35))
        if !restSeeded {
            restYaw = pose.yaw; restPitch = pose.pitch; restRoll = pose.roll
            restFlex = pose.flexion
            restSeeded = true
        } else {
            restYaw += Angle.delta(restYaw, pose.yaw) * restAlpha
            restPitch += Angle.delta(restPitch, pose.pitch) * restAlpha
            // Keep the pre-tilt center fixed while the head is tilted. Letting
            // a hold move center makes returning upright look like an opposite tilt.
            if rollF.dir == 0, holdRollDir == 0, !rollNeedsCenter {
                restRoll += Angle.delta(restRoll, pose.roll) * restAlpha
            }
            restFlex += Angle.delta(restFlex, pose.flexion) * restAlpha
        }

        let dYaw = Angle.delta(restYaw, pose.yaw)
        let dPitch = Angle.delta(restPitch, pose.pitch)
        let dRoll = Angle.delta(restRoll, pose.roll)
        let dFlex = Angle.delta(restFlex, pose.flexion)

        let s = Angle.clamp(config.sensitivity, 0, 1)
        let lookAmp = lerp(Angle.rad(20), Angle.rad(8), s)
        let nodAmp = lerp(Angle.rad(13), Angle.rad(5), s)
        let tiltAmp = lerp(Angle.rad(20), Angle.rad(9), s)
        let returnBand = lerp(Angle.rad(6.5), Angle.rad(3.5), s)
        let minRate = lerp(0.55, 0.26, s)

        detectPitch(pose, value: dPitch, flex: dFlex, lookAmp: lookAmp, nodAmp: nodAmp,
                    ret: returnBand, minRate: minRate,
                    isolated: abs(dYaw) < lookAmp && abs(dRoll) < tiltAmp)
        detectYaw(pose, value: dYaw, lookAmp: lookAmp, shakeAmp: nodAmp, ret: returnBand,
                  minRate: minRate, isolated: abs(dPitch) < lookAmp && abs(dRoll) < tiltAmp)
        if rollNeedsCenter {
            if abs(dRoll) <= returnBand, abs(pose.rollRate) < 0.5 {
                if rollSettledAt == nil { rollSettledAt = t }
                if let rollSettledAt, t - rollSettledAt >= 0.12 { rollNeedsCenter = false }
            } else {
                rollSettledAt = nil
            }
        }
        let isolatedTilt = abs(dYaw) < lookAmp && abs(dPitch) < nodAmp
        detectHold(t: t, pose: pose, dRoll: dRoll, amp: tiltAmp, isolated: isolatedTilt)
        if !rollNeedsCenter {
            detectTilt(pose, value: dRoll, amp: tiltAmp, ret: returnBand, minRate: minRate * 0.8,
                       isolated: isolatedTilt)
            if !rollNeedsCenter { detectRoll(t: t, pose: pose, dRoll: dRoll, amp: tiltAmp) }
        }
    }

    private func detectTilt(
        _ pose: HeadPose, value: Double, amp: Double, ret: Double, minRate: Double, isolated: Bool
    ) {
        let t = pose.time
        guard isolated else {
            if rollF.dir != 0 { awaitRollCenter() }
            return
        }
        if rollF.dir == 0 {
            let dir = value < 0 ? -1 : 1
            guard abs(value) >= amp, pose.rollRate * Double(dir) >= minRate else { return }
            rollF = Excursion(dir: dir, extremum: abs(value), started: t)
            return
        }
        let offset = value * Double(rollF.dir)
        rollF.extremum = max(rollF.extremum, offset)
        if t - rollF.started > 0.85 {
            awaitRollCenter()
        } else if offset <= ret {
            let tilt = rollF.dir > 0 ? GestureKind.tiltRight : .tiltLeft
            let mag = Angle.deg(rollF.extremum)
            awaitRollCenter()
            fire(tilt, t: t, pose: pose, mag: mag, conf: conf(mag: mag, q: pose.quality))
        }
    }

    private func awaitRollCenter() {
        rollNeedsCenter = true
        rollSettledAt = nil
        rollF = Excursion()
    }

    private func detectPitch(
        _ pose: HeadPose, value: Double, flex: Double, lookAmp: Double, nodAmp: Double,
        ret: Double, minRate: Double, isolated: Bool
    ) {
        let t = pose.time
        if pitchNeedsCenter {
            if abs(value) <= ret { pitchNeedsCenter = false }
            return
        }
        guard isolated else {
            pitchF = Excursion()
            pitchHeldAt = nil
            return
        }
        if pitchF.dir == 0 {
            let amp = value < 0 ? nodAmp : lookAmp
            guard abs(value) >= amp, abs(pose.pitchRate) >= minRate else { return }
            pitchF = Excursion(dir: value < 0 ? -1 : 1, extremum: abs(value), started: t)
            pitchFlexPeak = flex
            return
        }

        let offset = value * Double(pitchF.dir)
        let elapsed = t - pitchF.started
        pitchF.extremum = max(pitchF.extremum, offset)
        if abs(flex) > abs(pitchFlexPeak) { pitchFlexPeak = flex }
        if offset <= ret {
            let mag = Angle.deg(pitchF.extremum)
            if pitchF.dir < 0, elapsed <= 0.65, isActive(.nod) {
                fire(.nod, t: t, pose: pose, mag: mag, conf: conf(mag: mag, q: pose.quality))
            } else if elapsed <= 1.1, abs(pitchFlexPeak) >= nodAmp * 1.15 {
                let lean = pitchFlexPeak > 0 ? GestureKind.leanForward : .leanBack
                let flexMag = Angle.deg(abs(pitchFlexPeak))
                fire(lean, t: t, pose: pose, mag: flexMag, conf: conf(mag: flexMag, q: pose.quality))
            }
            pitchF = Excursion()
            pitchHeldAt = nil
            return
        }

        // A nod returns promptly. A look keeps the chin near its peak briefly.
        let look = pitchF.dir > 0 ? GestureKind.lookUp : .lookDown
        if isActive(look), pitchF.extremum >= lookAmp, offset >= lookAmp * 0.8,
           abs(pose.pitchRate) < 0.40 {
            if pitchHeldAt == nil { pitchHeldAt = t }
            if let pitchHeldAt, t - pitchHeldAt >= 0.24 {
                let mag = Angle.deg(pitchF.extremum)
                fire(look, t: t, pose: pose, mag: mag, conf: conf(mag: mag, q: pose.quality))
                pitchNeedsCenter = true
            }
        } else {
            pitchHeldAt = nil
        }
        if elapsed > 1.1 { pitchNeedsCenter = true }
        if pitchNeedsCenter {
            pitchF = Excursion()
            pitchHeldAt = nil
        }
    }

    private func detectYaw(
        _ pose: HeadPose, value: Double, lookAmp: Double, shakeAmp: Double,
        ret: Double, minRate: Double, isolated: Bool
    ) {
        let t = pose.time
        let rate = abs(pose.yawRate)
        if yawNeedsCenter {
            if abs(value) <= ret, rate < 0.5 {
                if yawSettledAt == nil { yawSettledAt = t }
                if let yawSettledAt, t - yawSettledAt >= 0.12 { yawNeedsCenter = false }
            } else {
                yawSettledAt = nil
            }
            return
        }
        guard isolated else {
            yawF = Excursion()
            yawReturnedAt = nil
            return
        }

        let canShake = isActive(.shake)
        if yawF.dir == 0 {
            let amp = canShake ? shakeAmp : lookAmp
            guard abs(value) >= amp, rate >= minRate else { return }
            yawF = Excursion(dir: value < 0 ? -1 : 1, extremum: abs(value), started: t)
            return
        }

        let offset = value * Double(yawF.dir)
        let elapsed = t - yawF.started
        let crossingTime = t - (yawReturnedAt ?? t)
        if canShake, offset <= -shakeAmp, elapsed <= 0.85, crossingTime <= 0.26 {
            let mag = Angle.deg(max(yawF.extremum, abs(value)))
            fire(.shake, t: t, pose: pose, mag: mag, conf: conf(mag: mag, q: pose.quality))
            yawF = Excursion()
            yawReturnedAt = nil
            yawSettledAt = nil
            yawNeedsCenter = true
            return
        }
        if offset > ret, yawReturnedAt == nil {
            yawF.extremum = max(yawF.extremum, offset)
            if elapsed > 0.95 {
                yawF = Excursion()
                yawSettledAt = nil
                yawNeedsCenter = true
            }
            return
        }

        // Wait only while a fast return may carry through center into a shake.
        if yawReturnedAt == nil { yawReturnedAt = t }
        if canShake, elapsed <= 0.85, crossingTime < 0.26, rate >= 0.5 || offset < -ret {
            return
        }
        if yawF.extremum >= lookAmp, elapsed <= 1.0 {
            let look = yawF.dir > 0 ? GestureKind.lookLeft : .lookRight
            let mag = Angle.deg(yawF.extremum)
            fire(look, t: t, pose: pose, mag: mag, conf: conf(mag: mag, q: pose.quality))
        }
        yawF = Excursion()
        yawReturnedAt = nil
    }

    private func detectHold(t: TimeInterval, pose: HeadPose, dRoll: Double, amp: Double, isolated: Bool) {
        let still = pose.gyroMag < 1.35
        let hold = dRoll > 0 ? GestureKind.tiltRightHold : .tiltLeftHold
        let dir = still && isolated && isActive(hold) && abs(dRoll) > amp ? (dRoll > 0 ? 1 : -1) : 0
        if dir == 0 {
            holdRollDir = 0
            holdRollSince = nil
            holdRollFired = false
            return
        }
        if dir != holdRollDir {
            holdRollDir = dir
            holdRollSince = t
            holdRollFired = false
        }
        if !holdRollFired {
            if !rollNeedsCenter, t - (holdRollSince ?? t) >= config.holdDuration {
                holdRollFired = fire(hold, t: t, pose: pose, mag: Angle.deg(abs(dRoll)), conf: 0.84)
                if holdRollFired { awaitRollCenter() }
                holdRepeatAt = t
            }
            return
        }
        // Held past the first fire: repeat at holdRepeatInterval for stepping actions.
        if t - holdRepeatAt >= config.holdRepeatInterval {
            holdRepeatAt = t
            fireRepeat(hold, t: t, pose: pose, mag: Angle.deg(abs(dRoll)))
        }
    }

    private func fireRepeat(_ kind: GestureKind, t: TimeInterval, pose: HeadPose, mag: Double) {
        onGesture?(GestureEvent(kind: kind, time: t, hostTime: pose.hostTime,
                                confidence: 0.7, magnitudeDeg: mag, repeated: true))
    }

    private func detectRoll(t: TimeInterval, pose: HeadPose, dRoll: Double, amp: Double) {
        guard abs(pose.rollRate) > 1.25, abs(pose.yawRate) > 0.6, abs(pose.pitch) < Angle.rad(24) else { return }
        if dRoll > amp, pose.rollRate > 0 {
            if fire(.rollRight, t: t, pose: pose, mag: Angle.deg(dRoll), conf: 0.68) { awaitRollCenter() }
        } else if dRoll < -amp, pose.rollRate < 0 {
            if fire(.rollLeft, t: t, pose: pose, mag: Angle.deg(abs(dRoll)), conf: 0.68) { awaitRollCenter() }
        }
    }

    private func isActive(_ kind: GestureKind) -> Bool {
        activeKinds?.contains(kind) ?? true
    }

    @discardableResult
    private func fire(_ kind: GestureKind, t: TimeInterval, pose: HeadPose, mag: Double, conf: Double) -> Bool {
        guard isActive(kind), t - lastAny >= config.cooldown * 0.42 else { return false }
        if let prev = lastFire[kind], t - prev < config.cooldown { return false }
        lastFire[kind] = t
        lastAny = t
        onGesture?(GestureEvent(kind: kind, time: t, hostTime: pose.hostTime, confidence: conf, magnitudeDeg: mag))
        return true
    }

    private func conf(mag: Double, q: Double) -> Double {
        Angle.clamp(q * (0.42 + 0.58 * Angle.clamp(mag / 28, 0, 1)), 0.2, 1)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}
