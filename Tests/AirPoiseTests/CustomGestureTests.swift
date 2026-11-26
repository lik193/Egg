import Foundation
import XCTest
@testable import AirPoiseCore

final class CustomGestureTests: XCTestCase {
    func testCustomGestureMatchesSignedMotionAcrossModerateTempoChanges() throws {
        let first = try example(axis: Vec3(1, 0, 0), duration: 0.64)
        let second = try example(axis: Vec3(1, 0.06, 0), duration: 0.68)
        let third = try example(axis: Vec3(1, -0.05, 0.04), duration: 0.72)
        var gesture = CustomGesture()
        gesture.examples = [first, second, third]

        let matching = try example(axis: Vec3(1, 0.06, -0.02), duration: 0.8)
        XCTAssertNotNil(gesture.matchScore(for: matching))
        let opposite = try example(axis: Vec3(-1, 0, 0), duration: 0.64)
        XCTAssertNil(gesture.matchScore(for: opposite))
        let wrongAxis = try example(axis: Vec3(0, 1, 0), duration: 0.64)
        XCTAssertNil(gesture.matchScore(for: wrongAxis))
    }

    func testCustomVoiceDictationAndSiriGesturesStayActiveWhenGesturesAreOff() throws {
        let recorded = try example(axis: Vec3(0, 1, 0), duration: 0.72)
        var voice = CustomGesture()
        voice.name = "Circle"
        voice.examples = [recorded, recorded, recorded]
        voice.action = BoundAction(kind: .listen)

        var ordinary = voice
        ordinary.id = UUID()
        ordinary.action = BoundAction(kind: .volume, volume: .up)
        var dictate = voice
        dictate.id = UUID()
        dictate.action = BoundAction(kind: .dictate)
        var siri = voice
        siri.id = UUID()
        siri.action = BoundAction(kind: .siri)
        var settings = AppSettings()
        settings.customGestures = [voice, ordinary, dictate, siri]
        XCTAssertEqual(settings.activeCustomGestures, [voice, ordinary, dictate, siri])

        settings.gesture.enabled = false
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.activeCustomGestures, [voice, dictate, siri])
        XCTAssertEqual(decoded.customGestures, settings.customGestures)
    }

    func testCaptureRequiresQuietAndEnoughAngularMotion() {
        var capture = GestureExampleCapture()
        let unarmed = feed(&capture, duration: 1.0) { _ in Vec3(0, 1.4, 0) }
        XCTAssertNil(unarmed)
        capture = GestureExampleCapture()
        let tiny = feed(&capture, duration: 1.6) { time in
            (0.44...1.1).contains(time) ? Vec3(0.08, 0, 0) : .zero
        }
        XCTAssertNil(tiny)
    }

    private func example(axis: Vec3, duration: Double) throws -> GestureExample {
        var capture = GestureExampleCapture()
        return try XCTUnwrap(feed(&capture, duration: duration + 0.88) { time in
            let progress = (time - 0.4) / duration
            guard (0...1).contains(progress) else { return .zero }
            return axis * (2 * sin(progress * 2 * .pi))
        })
    }

    private func feed(
        _ capture: inout GestureExampleCapture,
        duration: Double,
        rate: (Double) -> Vec3
    ) -> GestureExample? {
        for frame in 0...Int(duration / 0.04) {
            let time = Double(frame) * 0.04
            let sample = HeadSample(
                time: time, hostTime: Date(timeIntervalSinceReferenceDate: time),
                attitude: .identity, gravity: Vec3(0, 0, -1), userAcceleration: .zero,
                rotationRate: rate(time), heading: 0, ear: .left
            )
            if let result = capture.process(sample) { return result }
        }
        return nil
    }
}
