import Foundation

public struct DictationSettings: Codable, Equatable, Sendable {
    public var stopPhrase = "end dictation"
    /// Zero disables automatic submission after a pause.
    public var pauseLength: Double = 2.5

    public init() {}

    public var effectivePauseLength: Double {
        guard pauseLength.isFinite, pauseLength > 0 else { return 0 }
        return Angle.clamp(pauseLength, 0.5, 30)
    }

    public var hasStopPhrase: Bool { !Self.words(in: stopPhrase).isEmpty }

    /// Returns nil if the stop phrase is absent, or the text preceding it.
    public func textBeforeStopPhrase(in transcript: String) -> String? {
        let phrase = Self.words(in: stopPhrase)
        guard !phrase.isEmpty else { return nil }
        let suffix = Self.words(in: transcript).suffix(phrase.count)
        guard let first = suffix.first, suffix.count == phrase.count,
              zip(suffix, phrase).allSatisfy({ spoken, expected in
                  spoken.caseInsensitiveCompare(String(expected)) == .orderedSame
              }) else {
            return nil
        }
        var text = transcript[..<first.startIndex]
        while let last = text.last, last.isWhitespace || ",;:–—".contains(last) {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(in text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }
}
