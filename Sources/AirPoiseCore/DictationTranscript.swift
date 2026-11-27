import Foundation

/// Keeps earlier speech when the recognizer starts reporting a new phrase after a pause.
public struct DictationTranscript {
    private struct Hypothesis {
        var text: String
        var timing: ClosedRange<TimeInterval>?
    }

    private var completed = ""
    private var preserved = ""
    private var current = Hypothesis(text: "", timing: nil)
    private var beforePause: Hypothesis?

    public init() {}

    public var text: String { Self.join(completed, Self.join(preserved, current.text)) }

    public mutating func markPause() {
        if beforePause == nil, !current.text.isEmpty { beforePause = current }
    }

    public mutating func beginNextRequest() {
        completed = text
        preserved = ""
        current = Hypothesis(text: "", timing: nil)
        beforePause = nil
    }

    public mutating func update(_ text: String, timing: ClosedRange<TimeInterval>? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let words = Self.words(text)
        guard !words.isEmpty else { return }
        if beforePause == nil, Self.follows(current.timing, timing) { markPause() }

        let preservedWords = Self.words(preserved)
        if !preservedWords.isEmpty, words.starts(with: preservedWords),
           !Self.follows(current.timing, timing) {
            // Some final results include the earlier words again.
            guard words.count >= preservedWords.count + Self.words(current.text).count else { return }
            preserved = ""
            beforePause = nil
        }
        if let beforePause {
            let earlier = Self.words(beforePause.text)
            if Self.follows(beforePause.timing, timing) || !Self.sharesBeginning(earlier, words) {
                preserved = Self.join(preserved, beforePause.text)
                self.beforePause = nil
                current = Hypothesis(text: text, timing: timing)
                return
            } else if words.count < earlier.count {
                // The recognizer may briefly emit a shorter partial of the old phrase.
                return
            } else if words.count > earlier.count {
                self.beforePause = nil
            } else {
                self.beforePause = Hypothesis(text: text, timing: timing ?? beforePause.timing)
            }
        }
        current = Hypothesis(text: text, timing: timing ?? current.timing)
    }

    private static func follows(_ earlier: ClosedRange<TimeInterval>?, _ later: ClosedRange<TimeInterval>?) -> Bool {
        guard let earlier, let later else { return false }
        return later.lowerBound > earlier.upperBound + 0.20
    }

    private static func sharesBeginning(_ earlier: [Substring], _ later: [Substring]) -> Bool {
        let count = min(8, earlier.count, later.count)
        let beginning = later.prefix(count + 1)
        var next = beginning.startIndex
        var matches = 0
        for word in earlier.prefix(count) {
            if let index = beginning[next...].firstIndex(of: word) {
                matches += 1
                next = index + 1
            }
        }
        return count < 4 ? matches == count : matches * 4 >= count * 3
    }

    private static func words(_ text: String) -> [Substring] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }

    private static func join(_ left: String, _ right: String) -> String {
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }
}
