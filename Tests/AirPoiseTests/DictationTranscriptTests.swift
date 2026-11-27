import XCTest
@testable import AirPoiseCore

final class DictationTranscriptTests: XCTestCase {
    func testContinuationSurvivesShorterAndEmptySpeechResultsAfterAPause() {
        var transcript = DictationTranscript()
        transcript.update("Send the agenda tomorrow.")
        transcript.markPause()
        transcript.update("")
        transcript.update("Send the agenda")
        XCTAssertEqual(transcript.text, "Send the agenda tomorrow.")

        transcript.update("Also include the notes.")
        transcript.update("Also include the meeting notes.")
        XCTAssertEqual(transcript.text, "Send the agenda tomorrow. Also include the meeting notes.")
    }

    func testCumulativeRecognitionContinuesWithoutRepeatingText() {
        var transcript = DictationTranscript()
        transcript.update("Send the agenda tomorrow")
        transcript.markPause()
        transcript.update("Send the revised agenda tomorrow. Invite Alice too.")
        XCTAssertEqual(transcript.text, "Send the revised agenda tomorrow. Invite Alice too.")
    }

    func testRecognizerCanRestoreEarlierPhrasesInAFinalResult() {
        var transcript = DictationTranscript()
        transcript.update("Send the agenda tomorrow.")
        transcript.markPause()
        transcript.update("Invite Alice too.")
        transcript.update("Send the agenda tomorrow.")
        XCTAssertEqual(transcript.text, "Send the agenda tomorrow. Invite Alice too.")
        transcript.update("Send the agenda tomorrow. Invite Alice too!")
        XCTAssertEqual(transcript.text, "Send the agenda tomorrow. Invite Alice too!")
    }

    func testTimingPreservesAnIntentionalRepeat() {
        var transcript = DictationTranscript()
        transcript.update("One more time.", timing: 0.2...1.0)
        transcript.update("One more time.", timing: 1.6...2.3)
        XCTAssertEqual(transcript.text, "One more time. One more time.")
    }

    func testRequestRolloverKeepsEarlierPhrasesAndAllowsStopPhrase() {
        var transcript = DictationTranscript()
        let settings = DictationSettings()
        transcript.update("Bring your notes.")
        transcript.beginNextRequest()
        transcript.update("")
        transcript.beginNextRequest()
        transcript.update("And your laptop. End dictation.")
        XCTAssertEqual(settings.textBeforeStopPhrase(in: transcript.text), "Bring your notes. And your laptop.")
    }
}
