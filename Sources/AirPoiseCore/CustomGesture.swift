import Foundation

public struct CustomGesture: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var examples: [GestureExample] = []
    public var action = BoundAction()

    public init() {}

    public var title: String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "New gesture" : title
    }

    public func matchScore(for example: GestureExample) -> Double? {
        let scores = examples.compactMap { $0.distance(to: example) }.sorted()
        guard scores.count >= 2, scores[1] <= GestureExample.matchLimit else { return nil }
        return (scores[0] + scores[1]) / 2
    }
}

public struct GestureExample: Codable, Equatable, Sendable {
    static let matchLimit = 0.68
    private static let sampleCount = 20
    private let shape: [Vec3]
    private let duration: Double
    private let amount: Double

    fileprivate init?(points: [(time: TimeInterval, rate: Vec3)]) {
        guard let first = points.first, let last = points.last, points.count >= 4 else { return nil }
        let duration = last.time - first.time
        guard (0.12...2.4).contains(duration) else { return nil }
        var amount = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            amount += (a.rate.length + b.rate.length) / 2 * (b.time - a.time)
        }
        guard amount >= Angle.rad(6) else { return nil }

        var sampled: [Vec3] = []
        var index = 0
        for step in 0..<Self.sampleCount {
            let time = first.time + duration * Double(step) / Double(Self.sampleCount - 1)
            while index + 2 < points.count, points[index + 1].time < time { index += 1 }
            let a = points[index]
            let b = points[index + 1]
            let fraction = Angle.clamp((time - a.time) / (b.time - a.time), 0, 1)
            sampled.append(a.rate * (1 - fraction) + b.rate * fraction)
        }
        let rms = (sampled.reduce(0) { $0 + $1.dot($1) } / Double(sampled.count)).squareRoot()
        guard rms > 0 else { return nil }
        self.shape = sampled.map { $0 * (1 / rms) }
        self.duration = duration
        self.amount = amount
    }

    /// Compare signed motion on all three axes while allowing moderate speed and amplitude variation.
    public func distance(to other: GestureExample) -> Double? {
        guard shape.count == Self.sampleCount, other.shape.count == Self.sampleCount,
              (0.58...1.72).contains(other.duration / duration),
              (0.55...1.82).contains(other.amount / amount) else { return nil }
        let energy = zip(shape, other.shape).reduce(0.0) { sum, pair in
            let delta = pair.0 - pair.1
            return sum + delta.dot(delta)
        }
        return (energy / Double(Self.sampleCount)).squareRoot()
    }

    public func resembles(_ other: GestureExample) -> Bool {
        distance(to: other).map { $0 <= Self.matchLimit } ?? false
    }
}

/// Collects a short movement between two quiet periods using the AirPods gyroscope.
public struct GestureExampleCapture {
    private var points: [(time: TimeInterval, rate: Vec3)] = []
    private var quietSince: TimeInterval?
    private var lastTime: TimeInterval?
    private var lastMoving: TimeInterval?
    private var armed = false

    public var isCapturing: Bool { !points.isEmpty }

    public init() {}

    public mutating func process(_ sample: HeadSample) -> GestureExample? {
        let time = sample.time
        if let lastTime, time <= lastTime || time - lastTime > 0.22 { self = Self() }
        lastTime = time
        let speed = sample.rotationRate.length
        guard speed <= 6, sample.userAcceleration.length <= 0.7 else {
            self = Self()
            return nil
        }

        if let first = points.first, let lastMoving {
            if time - first.time > 2.65 {
                self = Self()
                return nil
            }
            points.append((time, sample.rotationRate))
            if speed >= 0.27 {
                self.lastMoving = time
            } else if time - lastMoving >= 0.24 {
                let motion = Array(points.prefix { $0.time <= lastMoving + 0.06 })
                self = Self()
                quietSince = lastMoving
                armed = true
                return GestureExample(points: motion)
            }
        } else if speed <= 0.24 {
            if quietSince == nil { quietSince = time }
            armed = time - (quietSince ?? time) >= 0.24
        } else if speed >= 0.38 {
            if armed {
                points.append((time, sample.rotationRate))
                lastMoving = time
            }
            armed = false
            quietSince = nil
        }
        return nil
    }
}
