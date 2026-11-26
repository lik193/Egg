import XCTest
@testable import AirPoiseCore

final class MathTests: XCTestCase {
    func testAngleWrap() {
        XCTAssertEqual(Angle.wrap(0), 0, accuracy: 1e-9)
        XCTAssertEqual(Angle.wrap(.pi), .pi, accuracy: 1e-9)
        XCTAssertEqual(Angle.wrap(3 * .pi), .pi, accuracy: 1e-6)
        XCTAssertEqual(Angle.wrap(-3 * .pi), -.pi, accuracy: 1e-6)
        XCTAssertEqual(Angle.delta(2.9, -2.9), Angle.wrap(-2.9 - 2.9), accuracy: 1e-9)
    }

    func testQuatRelativeIdentity() {
        let q = Quat(x: 0, y: 0.1, z: 0, w: 0.995).normalized
        let rel = q.relative(to: q)
        XCTAssertEqual(rel.x, 0, accuracy: 1e-6)
        XCTAssertEqual(rel.y, 0, accuracy: 1e-6)
        XCTAssertEqual(rel.z, 0, accuracy: 1e-6)
        XCTAssertEqual(abs(rel.w), 1, accuracy: 1e-6)
    }

    private func axisAngle(_ ax: Vec3, _ theta: Double) -> Quat {
        let s = sin(theta / 2), c = cos(theta / 2)
        return Quat(x: ax.x * s, y: ax.y * s, z: ax.z * s, w: c).normalized
    }

    func testHeadphoneEulerNodIsPitchUp() {
        // Rotation about +x (right ear) = nod: chin up is positive pitch.
        let q = axisAngle(Vec3(1, 0, 0), Angle.rad(20))
        let e = q.headphoneEuler
        XCTAssertEqual(e.pitch, Angle.rad(20), accuracy: 1e-6)
        XCTAssertEqual(e.yaw, 0, accuracy: 1e-6)
        XCTAssertEqual(e.roll, 0, accuracy: 1e-6)
    }

    func testHeadphoneEulerTurnIsYawLeft() {
        // Rotation about +z (crown): nose goes toward -x (left ear) ⇒ look left = positive yaw.
        let q = axisAngle(Vec3(0, 0, 1), Angle.rad(30))
        let e = q.headphoneEuler
        XCTAssertEqual(e.yaw, Angle.rad(30), accuracy: 1e-6)
        XCTAssertEqual(e.pitch, 0, accuracy: 1e-6)
        XCTAssertEqual(e.roll, 0, accuracy: 1e-6)
    }

    func testHeadphoneEulerTiltIsRollRightEarDown() {
        // Rotation about +y (nose): crown (+z) tips toward +x = right ear toward right shoulder.
        let q = axisAngle(Vec3(0, 1, 0), Angle.rad(25))
        let e = q.headphoneEuler
        XCTAssertEqual(e.roll, Angle.rad(25), accuracy: 1e-6)
        XCTAssertEqual(e.yaw, 0, accuracy: 1e-6)
        XCTAssertEqual(e.pitch, 0, accuracy: 1e-6)
    }

    func testGravityFrameFlexionChinDownIsPositive() {
        // AirPods upright: gravity ~ -z. Chin down tips nose toward world-down,
        // so gravity gains +y (nose) component ⇒ flexion > 0.
        let frame = GravityFrame.capture(gravity: Vec3(0, 0, -1))
        XCTAssertEqual(frame.flexion(gravity: Vec3(0, 0, -1)), 0, accuracy: 1e-9)
        let chinDown = frame.flexion(gravity: Vec3(0, 0.5, -0.866).normalized)
        XCTAssertGreaterThan(chinDown, Angle.rad(20))
        let chinUp = frame.flexion(gravity: Vec3(0, -0.5, -0.866).normalized)
        XCTAssertLessThan(chinUp, Angle.rad(-20))
    }

    func testGravityFrameLateralTiltRightIsPositive() {
        let frame = GravityFrame.capture(gravity: Vec3(0, 0, -1))
        let tiltRight = frame.lateral(gravity: Vec3(0.5, 0, -0.866).normalized)
        XCTAssertGreaterThan(tiltRight, Angle.rad(20))
        let tiltLeft = frame.lateral(gravity: Vec3(-0.5, 0, -0.866).normalized)
        XCTAssertLessThan(tiltLeft, Angle.rad(-20))
    }

    func testFlexionGrowsWhenGravityMovesForward() {
        let g0 = Vec3(0, -1, 0)
        let frame = GravityFrame.capture(gravity: g0, preferForward: Vec3(0, 0, -1))
        let gDown = Vec3(0, -0.87, -0.5).normalized
        let flex = frame.flexion(gravity: gDown)
        XCTAssertGreaterThan(abs(flex), Angle.rad(20))
    }

    func testOneEuroSettles() {
        let f = OneEuroFilter(minCutoff: 1.0, beta: 0.04)
        var y = 0.0
        for i in 0..<80 {
            y = f.filter(10, t: Double(i) * 0.04)
        }
        XCTAssertEqual(y, 10, accuracy: 0.15)
    }

    func testGravityFrameZeroAtCapture() {
        let g = Vec3(0.05, -0.98, -0.15)
        let frame = GravityFrame.capture(gravity: g)
        XCTAssertEqual(frame.flexion(gravity: g), 0, accuracy: 1e-9)
        XCTAssertEqual(frame.lateral(gravity: g), 0, accuracy: 1e-9)
        XCTAssertEqual(frame.totalTilt(gravity: g), 0, accuracy: 1e-9)
    }

    func testCalibratedPitchAndTiltFollowLearnedAnatomicalAxes() {
        let estimator = PoseEstimator()
        estimator.config.angleMinCutoff = 1_000
        let down = Vec3(0, 0, -1)
        let startingHeading = axisAngle(Vec3(0, 0, 1), Angle.rad(76))
        // A quarter-turn of the sensor's horizontal axes makes +y the right-ear axis.
        let lookUp = axisAngle(Vec3(0, 1, 0), Angle.rad(25))
        let raisedGravity = lookUp.inverse.rotate(down)
        let frame = GravityFrame.capture(gravity: down, preferForward: (down - raisedGravity).normalized)
        estimator.calibrate(from: sample(startingHeading, gravity: down, t: 0), frame: frame)

        let pitchPose = estimator.process(sample(startingHeading.multiplied(by: lookUp), gravity: raisedGravity,
                                                rate: Vec3(0, 2, 0), t: 0.04))
        XCTAssertEqual(pitchPose.pitchDeg, 25, accuracy: 0.15)
        XCTAssertEqual(pitchPose.rollDeg, 0, accuracy: 0.15)
        XCTAssertEqual(pitchPose.yawDeg, 0, accuracy: 0.15)
        XCTAssertEqual(pitchPose.pitchRate, 2, accuracy: 1e-6)
        XCTAssertEqual(pitchPose.rollRate, 0, accuracy: 1e-6)

        let tilt = axisAngle(frame.forward, Angle.rad(21))
        let tiltPose = estimator.process(sample(startingHeading.multiplied(by: tilt), gravity: tilt.inverse.rotate(down),
                                               rate: frame.forward * 2, t: 0.08))
        XCTAssertEqual(tiltPose.rollDeg, 21, accuracy: 0.15)
        XCTAssertEqual(tiltPose.pitchDeg, 0, accuracy: 0.15)
        XCTAssertEqual(tiltPose.rollRate, 2, accuracy: 1e-6)
    }

    func testYawReanchorRetainsUprightPitchAndNeedsNoCadenceWarmup() {
        let estimator = PoseEstimator()
        estimator.config.angleMinCutoff = 1_000
        let down = Vec3(0, 0, -1)
        let bowed = axisAngle(Vec3(1, 0, 0), Angle.rad(-19))
        let bowedGravity = bowed.inverse.rotate(down)
        estimator.restore(frame: GravityFrame.capture(gravity: down))
        _ = estimator.process(sample(.identity, gravity: down, t: 0))
        let reconnect = sample(bowed, gravity: bowedGravity, t: 1_000)
        estimator.recaptureAttitude(from: reconnect)
        let beforeTurn = estimator.process(reconnect)
        XCTAssertEqual(beforeTurn.pitchDeg, -19, accuracy: 1e-6)
        XCTAssertEqual(beforeTurn.hz, 25, accuracy: 1e-6)

        let turn = axisAngle(Vec3(0, 0, 1), Angle.rad(22))
        let afterTurn = estimator.process(sample(turn.multiplied(by: bowed), gravity: bowedGravity,
                                                rate: bowedGravity * -2, t: 1_000.04))
        XCTAssertEqual(afterTurn.yawDeg, 22, accuracy: 0.15)
        XCTAssertEqual(afterTurn.yawRate, 2, accuracy: 1e-6)
        XCTAssertEqual(afterTurn.pitchDeg, -19, accuracy: 1e-6)
    }

    private func sample(_ attitude: Quat, gravity: Vec3, rate: Vec3 = .zero, t: TimeInterval) -> HeadSample {
        HeadSample(time: t, hostTime: Date(), attitude: attitude, gravity: gravity,
                   userAcceleration: .zero, rotationRate: rate, heading: 0, ear: .right)
    }
}

final class GestureTests: XCTestCase {
    func testNodFiresOnDownAndReturn() {
        let eng = GestureEngine()
        var kinds: [GestureKind] = []
        eng.onGesture = { kinds.append($0.kind) }
        eng.config.sensitivity = 0.8
        eng.config.cooldown = 0.01

        var t = 0.0
        // settle rest
        for _ in 0..<20 {
            t += 0.04
            eng.process(makePose(pitchDeg: 0, t: t))
        }
        // chin down
        for p in stride(from: 0.0, through: -22, by: -3) {
            t += 0.04
            eng.process(makePose(pitchDeg: p, pitchRate: -2, t: t))
        }
        // return
        for p in stride(from: -22.0, through: 0, by: 4) {
            t += 0.04
            eng.process(makePose(pitchDeg: p, pitchRate: 2, t: t))
        }
        XCTAssertEqual(kinds, [.nod])
    }

    func testLookLeftFlick() {
        let eng = GestureEngine()
        var kinds: [GestureKind] = []
        eng.onGesture = { kinds.append($0.kind) }
        eng.config.sensitivity = 0.85
        eng.config.cooldown = 0.01

        var t = 0.0
        for _ in 0..<15 { t += 0.04; eng.process(makePose(t: t)) }
        for y in stride(from: 0.0, through: 28, by: 5) {
            t += 0.04
            eng.process(makePose(yawDeg: y, yawRate: 2.2, t: t))
        }
        for y in stride(from: 28.0, through: 0, by: -6) {
            t += 0.04
            eng.process(makePose(yawDeg: y, yawRate: -1.5, t: t))
        }
        eng.process(makePose(t: t + 0.04))
        XCTAssertEqual(kinds, [.lookLeft])
    }

    func testSubtleNodThroughPoseSmoothing() {
        XCTAssertEqual(recognizeMotion(pitch: true, angles: [0, -3, -6, -10, -13, -13, -10, -6, -3, 0]), [.nod])
    }

    func testHeldLookDownDoesNotAlsoNodOnReturn() {
        let angles = [0.0, -5, -10, -15, -18] + Array(repeating: -18.0, count: 10) + [-14, -10, -5, 0]
        XCTAssertEqual(recognizeMotion(pitch: true, angles: angles), [.lookDown])
        XCTAssertEqual(recognizeMotion(pitch: true, angles: angles.map { -$0 }), [.lookUp])
    }

    func testSmallShakeThroughPoseSmoothingDoesNotAlsoFireGlance() {
        let angles = [0.0, 4, 8, 12, 15, 11, 6, 1, -4, -9, -13, -15, -11, -6, -2, 0]
        XCTAssertEqual(recognizeMotion(pitch: false, angles: angles), [.shake])
        XCTAssertEqual(recognizeMotion(pitch: false, angles: angles.map { -$0 }), [.shake])
    }

    func testInactiveShakeLeavesGlancesAvailableImmediately() {
        let eng = GestureEngine()
        eng.activeKinds = [.lookLeft]
        var kinds: [GestureKind] = []
        eng.onGesture = { kinds.append($0.kind) }
        eng.process(makePose(t: 0))
        eng.process(makePose(yawDeg: 16, yawRate: 2, t: 0.12))
        eng.process(makePose(yawDeg: 3, yawRate: -2, t: 0.24))
        XCTAssertEqual(kinds, [.lookLeft])
    }

    func testBoundTiltHoldRepeatsWithoutFiringTiltOnRelease() {
        let eng = GestureEngine()
        eng.config.holdDuration = 0.25
        eng.config.holdRepeatInterval = 0.12
        var events: [GestureEvent] = []
        eng.onGesture = { events.append($0) }
        eng.process(makePose(t: 0))
        eng.process(makePose(rollDeg: 19, rollRate: 2, t: 0.12))
        for t in stride(from: 0.16, through: 0.68, by: 0.04) {
            eng.process(makePose(rollDeg: 19, t: t))
        }
        for (index, roll) in [18.0, 15, 11, 7, 2].enumerated() {
            eng.process(makePose(rollDeg: roll, rollRate: -2, t: 0.72 + Double(index) * 0.04))
        }
        XCTAssertEqual(events.map(\.kind), [.tiltRightHold, .tiltRightHold, .tiltRightHold])
        XCTAssertEqual(events.map(\.repeated), [false, true, true])
    }

    func testTiltOvershootOnlyFiresAgainAfterSettledCenter() {
        let eng = GestureEngine()
        eng.activeKinds = [.tiltLeft, .tiltRight]
        eng.config.cooldown = 0.01
        var kinds: [GestureKind] = []
        eng.onGesture = { kinds.append($0.kind) }
        let angles: [(Double, Double)] = [
            (0, 0), (-18, -2), (-20, 0), (-3, 2), (17, 2), (0, -2),
            (0, 0), (0, 0), (0, 0), (18, 2), (20, 0), (3, -2)
        ]
        for (index, motion) in angles.enumerated() {
            eng.process(makePose(rollDeg: motion.0, rollRate: motion.1, t: Double(index) * 0.08))
        }
        XCTAssertEqual(kinds, [.tiltLeft, .tiltRight])
    }

    func testLongTiltDoesNotMoveBaselineOrTriggerOppositeOnReturn() {
        let eng = GestureEngine()
        eng.activeKinds = [.tiltLeftHold, .tiltRight]
        eng.config.cooldown = 0.01
        var kinds: [GestureKind] = []
        eng.onGesture = { if !$0.repeated { kinds.append($0.kind) } }
        eng.process(makePose(t: 0))
        eng.process(makePose(rollDeg: -22, rollRate: -2, t: 0.04))
        for n in 2...240 {
            eng.process(makePose(rollDeg: -22, t: Double(n) * 0.04))
        }
        for (index, roll) in [-18.0, -12, -6, 0, 4, 1, 0].enumerated() {
            eng.process(makePose(rollDeg: roll, rollRate: roll == 0 ? 0 : 1, t: 9.64 + Double(index) * 0.04))
        }
        XCTAssertEqual(kinds, [.tiltLeftHold])
    }

    func testRestDoesNotFireNod() {
        let eng = GestureEngine()
        var kinds: [GestureKind] = []
        eng.onGesture = { kinds.append($0.kind) }
        var t = 0.0
        for _ in 0..<80 {
            t += 0.04
            eng.process(makePose(pitchDeg: -16, t: t)) // held slouch
        }
        XCTAssertFalse(kinds.contains(.nod), "slouch should not be a nod, got \(kinds)")
    }

    private func recognizeMotion(pitch: Bool, angles: [Double]) -> [GestureKind] {
        let estimator = PoseEstimator()
        let engine = GestureEngine()
        var events: [GestureKind] = []
        engine.onGesture = { events.append($0.kind) }
        let upright = Vec3(0, 0, -1)
        let measurements = Array(repeating: 0.0, count: 12) + angles + Array(repeating: 0.0, count: 14)
        var previousAngle = 0.0
        for (index, degrees) in measurements.enumerated() {
            let angle = Angle.rad(degrees)
            let rate = (angle - previousAngle) / 0.04
            previousAngle = angle
            let half = sin(angle / 2)
            let attitude = Quat(x: pitch ? half : 0, y: 0, z: pitch ? 0 : half, w: cos(angle / 2))
            let sample = HeadSample(
                time: Double(index) * 0.04, hostTime: Date(), attitude: attitude,
                gravity: attitude.inverse.rotate(upright), userAcceleration: .zero,
                rotationRate: pitch ? Vec3(rate, 0, 0) : Vec3(0, 0, rate), heading: 0, ear: .right
            )
            engine.process(estimator.process(sample))
        }
        return events
    }
}

func makePose(
    yawDeg: Double = 0,
    pitchDeg: Double = 0,
    rollDeg: Double = 0,
    flexionDeg: Double = 0,
    lateralDeg: Double = 0,
    yawRate: Double = 0,
    pitchRate: Double = 0,
    rollRate: Double = 0,
    t: Double,
    calibrated: Bool = true,
    host: Date = Date(),
    quality: Double = 1,
    accel: Double = 0,
    gyro: Double? = nil
) -> HeadPose {
    HeadPose(
        time: t,
        hostTime: host,
        yaw: Angle.rad(yawDeg),
        pitch: Angle.rad(pitchDeg),
        roll: Angle.rad(rollDeg),
        yawRate: yawRate,
        pitchRate: pitchRate,
        rollRate: rollRate,
        flexion: Angle.rad(flexionDeg),
        lateral: Angle.rad(lateralDeg),
        accelMag: accel,
        gyroMag: gyro ?? hypot(yawRate, hypot(pitchRate, rollRate)),
        quality: quality,
        hz: 25,
        ear: .right,
        calibrated: calibrated
    )
}

