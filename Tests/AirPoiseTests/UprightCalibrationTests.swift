import Foundation
import XCTest
@testable import AirPoiseCore

final class UprightCalibrationTests: XCTestCase {
    func testUprightAndLearnedDirectionSaveWithoutARequiredReturn() throws {
        let upright = Vec3(0, 0, -1)
        let angle = Angle.rad(12)
        let chinUp = Vec3(-sin(angle), 0, -cos(angle))
        var capture = try XCTUnwrap(UprightCalibration(recent: [sample(0, gravity: upright)]))
        XCTAssertEqual(capture.upright.g0, upright)
        XCTAssertFalse(capture.directionSaved)

        let moving = Vec3(0.4, 0, 0)
        XCTAssertNil(capture.process(sample(0.08, gravity: upright)))
        XCTAssertNil(capture.process(sample(0.12, gravity: chinUp, motion: moving)))
        XCTAssertNil(capture.process(sample(0.12, gravity: upright)))
        let update = try XCTUnwrap(capture.process(sample(0.24, gravity: chinUp, motion: moving)))
        guard case .directionSaved(let frame) = update else {
            return XCTFail("Direction should save during the chin raise.")
        }
        XCTAssertEqual(frame.forward.dot(Vec3(1, 0, 0)), 1, accuracy: 1e-8)
        XCTAssertEqual(frame.right.dot(Vec3(0, -1, 0)), 1, accuracy: 1e-8)
        XCTAssertTrue(capture.directionSaved)

        var settings = AppSettings()
        settings.uprightReference = frame
        let saved = try JSONEncoder().encode(settings)
        let reference = try XCTUnwrap(JSONDecoder().decode(AppSettings.self, from: saved).uprightReference)
        let estimator = PoseEstimator()
        estimator.restore(frame: reference)
        // Reconnect with the head raised. The saved upright remains pitch zero.
        let pose = estimator.process(sample(3, gravity: chinUp))
        XCTAssertEqual(pose.pitchDeg, 12, accuracy: 1e-8)
        XCTAssertEqual(pose.rollDeg, 0, accuracy: 1e-8)
        XCTAssertEqual(pose.yawDeg, 0, accuracy: 1e-8)

        XCTAssertNil(capture.process(sample(0.28, gravity: upright, motion: Vec3(2, 0, 0))))
        let returnUpdate = capture.process(sample(0.32, gravity: upright, motion: moving))
        guard case .returnedToCenter? = returnUpdate else {
            return XCTFail("The first centered sample should resume recognition.")
        }
    }

    func testUprightOnlyPreservesPreviouslyLearnedForward() throws {
        let previous = GravityFrame.capture(gravity: Vec3(0, 0, -1), preferForward: Vec3(-1, 0, 0))
        let newUpright = Vec3(0, 0.12, -0.99).normalized
        let latest = sample(1, gravity: newUpright, motion: Vec3(0.45, 0, 0))
        let capture = try XCTUnwrap(UprightCalibration(recent: [latest], previous: previous))
        XCTAssertEqual(capture.upright.forward, previous.forward)
        XCTAssertEqual(capture.upright.g0.dot(newUpright), 1, accuracy: 1e-8)
    }

    func testUprightAveragesOnlyNearbySamplesFromCurrentStream() throws {
        let id = UUID()
        let quietGravity = Vec3(0.04, 0, -1).normalized
        let upright = Vec3(0, 0, -1)
        let history = [
            sample(0, gravity: quietGravity, streamID: id),
            sample(0.90, gravity: quietGravity, streamID: UUID()),
            sample(0.94, gravity: quietGravity, streamID: id),
            sample(0.98, gravity: upright, streamID: id),
            sample(1, gravity: .zero, streamID: id)
        ]
        let capture = try XCTUnwrap(UprightCalibration(recent: history))
        XCTAssertEqual(capture.center.time, 0.98, accuracy: 1e-8)
        XCTAssertEqual(capture.upright.g0.x, (quietGravity + upright).normalized.x, accuracy: 1e-8)
        XCTAssertNil(UprightCalibration(recent: [history[0], history[4]]))
    }

    private func sample(_ time: Double, gravity: Vec3, motion: Vec3 = .zero, streamID: UUID? = nil) -> HeadSample {
        HeadSample(time: time, hostTime: Date(), attitude: .identity, gravity: gravity,
                   userAcceleration: .zero, rotationRate: motion, heading: 0, ear: .right, streamID: streamID)
    }
}
