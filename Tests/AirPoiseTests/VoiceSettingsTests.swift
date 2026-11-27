import Foundation
import XCTest
@testable import AirPoiseCore

final class VoiceSettingsTests: XCTestCase {
    func testVoiceBindingRequiresAnExactAssignedPhrase() {
        var binding = VoiceBinding(phrase: "  Lights on ", action: BoundAction(kind: .speak))
        XCTAssertTrue(binding.matches("Lights ON!"))
        XCTAssertFalse(binding.matches("Don't turn the lights on."))
        binding.action.enabled = false
        XCTAssertFalse(binding.matches("Lights on"))
        binding.action = BoundAction(kind: .listen)
        XCTAssertFalse(binding.matches("Lights on"))
        binding.phrase = "..."
        XCTAssertFalse(binding.isAssigned)
    }

    func testVoiceBindingsRoundTripAndLegacySettingsDecode() throws {
        var settings = AppSettings()
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(settings)) as? [String: Any])
        json["onboardingComplete"] = true
        json["posture"] = ["enabled": true]
        json["gravityFrame"] = try JSONSerialization.jsonObject(
            with: encoder.encode(GravityFrame.capture(gravity: Vec3(0, 0, -1)))
        )
        let legacy = try decoder.decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(legacy.voiceBindings.isEmpty)
        XCTAssertEqual(legacy.dictation, DictationSettings())
        XCTAssertEqual(legacy, settings)

        settings.voiceBindings = [VoiceBinding(phrase: "Raise volume", action: BoundAction(kind: .volume, volume: .up))]
        settings.dictation.stopPhrase = "insert that"
        settings.dictation.pauseLength = 6.5
        settings.motionPauseShortcut = Keystroke(keyCode: 35, option: true, command: true, display: "⌥⌘P")
        settings.gestureToggleShortcut = Keystroke(keyCode: 5, option: true, command: true, display: "⌥⌘G")
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: encoder.encode(settings)), settings)
    }

    func testGesturesOffKeepsOnlyEnabledVoiceDictationAndSiriTriggers() {
        var settings = AppSettings()
        let nod = GestureBinding(gesture: .nod, action: .media(.playPause, label: "Play / Pause"))
        let voice = GestureBinding(gesture: .tiltRightHold, action: BoundAction(kind: .listen))
        let dictate = GestureBinding(gesture: .lookUp, action: BoundAction(kind: .dictate))
        let siri = GestureBinding(gesture: .lookDown, action: BoundAction(kind: .siri))
        settings.bindings = [
            nod, voice, dictate, siri,
            GestureBinding(gesture: .lookLeft, action: BoundAction(kind: .listen, enabled: false)),
            GestureBinding(gesture: .tiltLeft, action: BoundAction(kind: .siri, enabled: false)),
            GestureBinding(gesture: .tiltRight, action: BoundAction(kind: .dictate), enabled: false),
            GestureBinding(gesture: .shake, action: BoundAction(kind: .listen), enabled: false)
        ]
        let command = VoiceBinding(phrase: "Open website", action: BoundAction(kind: .openURL, url: "https://example.com"))
        settings.voiceBindings = [command, VoiceBinding()]
        XCTAssertEqual(settings.activeGestureBindings, [nod, voice, dictate, siri])
        XCTAssertEqual(settings.activeVoiceBindings, [command])
        settings.gesture.enabled = false
        XCTAssertEqual(settings.activeGestureBindings, [voice, dictate, siri])
        XCTAssertEqual(settings.activeVoiceBindings, [command])
        settings.globalPause = true
        XCTAssertTrue(settings.activeGestureBindings.isEmpty)
        XCTAssertEqual(settings.activeVoiceBindings, [command])
    }

    func testDictationStopPhraseStripsOnlyTheSpokenSuffix() {
        var settings = DictationSettings()
        XCTAssertEqual(settings.textBeforeStopPhrase(in: "Hello, world. END dictation!"), "Hello, world.")
        XCTAssertEqual(settings.textBeforeStopPhrase(in: "Bring pencils, end-dictation!"), "Bring pencils")
        XCTAssertEqual(settings.textBeforeStopPhrase(in: "End dictation."), "")
        XCTAssertNil(settings.textBeforeStopPhrase(in: "End dictation later."))
        XCTAssertNil(settings.textBeforeStopPhrase(in: "Pretend dictation."))
        settings.stopPhrase = "terminate"
        XCTAssertEqual(settings.textBeforeStopPhrase(in: "— Keep this text! Terminate."), "— Keep this text!")
        settings.stopPhrase = " "
        XCTAssertNil(settings.textBeforeStopPhrase(in: "Keep this text."))
    }

    func testDictationPauseDefaultsAndBounds() {
        var settings = DictationSettings()
        XCTAssertEqual(settings.effectivePauseLength, 2.5)
        settings.pauseLength = 0
        XCTAssertEqual(settings.effectivePauseLength, 0)
        settings.pauseLength = 0.1
        XCTAssertEqual(settings.effectivePauseLength, 0.5)
        settings.pauseLength = 50
        XCTAssertEqual(settings.effectivePauseLength, 30)
    }

    func testLegacyGesturesMigrateWithoutReplacingExistingSingleBinding() {
        var settings = AppSettings()
        let preferredNod = GestureBinding(gesture: .nod, action: BoundAction(kind: .speak, text: "Hello"))
        settings.bindings = [
            preferredNod,
            GestureBinding(gesture: .doubleNod, action: .media(.playPause, label: "Play / Pause")),
            GestureBinding(gesture: .shake, action: BoundAction(kind: .none, label: "Unassigned")),
            GestureBinding(gesture: .doubleShake, action: BoundAction(kind: .notification, label: "Ping", text: "AirPoise is listening."))
        ]

        settings.migrateDoubleGestures()
        XCTAssertEqual(settings.bindings.count, 2)
        XCTAssertEqual(settings.bindings.first, preferredNod)
        XCTAssertEqual(settings.bindings.last?.gesture, .shake)
        XCTAssertEqual(settings.bindings.last?.action.kind, .listen)
        let migrated = settings.bindings
        settings.migrateDoubleGestures()
        XCTAssertEqual(settings.bindings, migrated)
    }
}
