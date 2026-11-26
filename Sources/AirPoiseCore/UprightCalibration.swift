import Foundation

/// Captures upright from recent motion and optionally learns the wearer's forward axis.
public struct UprightCalibration {
    public enum Update {
        case directionSaved(GravityFrame)
        case returnedToCenter
    }

    public let center: HeadSample
    public let upright: GravityFrame
    public private(set) var directionSaved = false

    private var raisedAt: TimeInterval?
    private var lastRaisedTime: TimeInterval?
    private var raisedGravity = Vec3.zero

    public init?(recent: [HeadSample], previous: GravityFrame? = nil) {
        guard let latest = recent.last,
              var center = recent.last(where: {
                  (0...0.25).contains(latest.time - $0.time) && Self.sameSensor($0, latest)
                      && (0.7...1.3).contains($0.gravity.length)
              }) else { return nil }

        let currentGravity = center.gravity.normalized
        var sum = currentGravity
        for sample in recent where sample.time < center.time && center.time - sample.time <= 0.22 {
            let gravity = sample.gravity.normalized
            if Self.sameSensor(sample, center), gravity.dot(currentGravity) >= cos(Angle.rad(5)),
               sample.rotationRate.length < 0.8, sample.userAcceleration.length < 0.25 {
                sum = sum + gravity
            }
        }
        center.gravity = sum.normalized
        self.center = center
        upright = GravityFrame.capture(gravity: center.gravity, preferForward: previous?.forward ?? Vec3(0, 1, 0))
    }

    /// A brief chin raise saves the direction immediately. Returning toward
    /// center only determines when it is safe to resume running actions.
    public mutating func process(_ sample: HeadSample) -> Update? {
        guard Self.sameSensor(sample, center), sample.time > center.time else { return nil }
        if let lastRaisedTime, sample.time <= lastRaisedTime { return nil }
        let gravity = sample.gravity.normalized
        let dot = upright.g0.dot(gravity)
        if directionSaved {
            return dot >= cos(Angle.rad(8)) && sample.rotationRate.length < 0.85 ? .returnedToCenter : nil
        }
        guard (0.7...1.3).contains(sample.gravity.length),
              (cos(Angle.rad(43))...cos(Angle.rad(8))).contains(dot),
              sample.rotationRate.length < 1.25, sample.userAcceleration.length < 0.30 else {
            raisedAt = nil
            lastRaisedTime = nil
            return nil
        }

        if let raisedAt, let lastRaisedTime, sample.time - lastRaisedTime <= 0.30,
           gravity.dot(raisedGravity) >= cos(Angle.rad(6)) {
            self.lastRaisedTime = sample.time
            if sample.time - raisedAt >= 0.08 {
                let forward = (upright.g0 - (raisedGravity + gravity).normalized).normalized
                directionSaved = true
                return .directionSaved(GravityFrame.capture(gravity: upright.g0, preferForward: forward))
            }
        } else {
            raisedAt = sample.time
            lastRaisedTime = sample.time
            raisedGravity = gravity
        }
        return nil
    }

    private static func sameSensor(_ lhs: HeadSample, _ rhs: HeadSample) -> Bool {
        lhs.streamID == rhs.streamID && (lhs.ear == rhs.ear || lhs.ear == .unknown || rhs.ear == .unknown)
    }
}
