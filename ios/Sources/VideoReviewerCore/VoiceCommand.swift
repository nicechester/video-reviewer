import Foundation

public enum VoiceCommand: Equatable {
    case start, stop, replay
}

public enum VoiceContext: Equatable {
    case idle, recording, review, idleWithClip
}

/// Diagnostic result of one matcher evaluation. `process` returns only `command`.
struct VoiceCommandEvaluation {
    enum Rejection: String {
        case noNewWords = "no-new-words"
        case noCommandWord = "no-command-word"
        case state
        case notIsolated = "not-isolated"
        case cooldown
        case minAge = "min-age"
    }

    var command: VoiceCommand?
    var rejection: Rejection?
    var words: [String]
    var newIndices: Range<Int>
    var consumedBefore: Int
    var consumedAfter: Int
}

public struct VoiceCommandMatcher {
    public static let isolationGap: TimeInterval = 0.6
    public static let cooldown: TimeInterval = 1.5
    public static let minimumRecordingAge: TimeInterval = 1.0

    private var consumedWords: [String] = []
    private var lastFireTime: TimeInterval?
    private var recordingStartTime: TimeInterval?
    private var commandIndex: Int?
    private var retainedTail: [String] = []

    public init() {}

    /// Evaluates only the words past the consumed index. `precededBySilence` describes the newest word.
    public mutating func process(transcript: String, isRecording: Bool, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommand? {
        process(transcript: transcript, context: isRecording ? .recording : .idle, at: time, precededBySilence: precededBySilence)
    }

    public mutating func process(transcript: String, context: VoiceContext, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommand? {
        evaluate(transcript: transcript, context: context, at: time, precededBySilence: precededBySilence).command
    }

    mutating func evaluate(transcript: String, isRecording: Bool, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommandEvaluation {
        evaluate(transcript: transcript, context: isRecording ? .recording : .idle, at: time, precededBySilence: precededBySilence)
    }

    mutating func evaluate(transcript: String, context: VoiceContext, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommandEvaluation {
        let words = Self.normalizedWords(from: transcript)
        let consumedBefore = consumedWords.count
        defer { retainCurrentTail() }

        // The recognizer may rewrite words it already reported. Words are only consumed while they still match
        // the consumed prefix; otherwise the transcript is evaluated from the start.
        let shared = min(consumedWords.count, words.count)
        if words.prefix(shared) != consumedWords.prefix(shared) {
            consumedWords = []
        }
        if words.count <= consumedWords.count {
            consumedWords = words
            return VoiceCommandEvaluation(command: nil, rejection: .noNewWords, words: words,
                                          newIndices: words.count..<words.count,
                                          consumedBefore: consumedBefore, consumedAfter: words.count)
        }

        let newIndices = consumedWords.count..<words.count
        consumedWords = words

        var rejection: VoiceCommandEvaluation.Rejection = .noCommandWord
        for index in newIndices {
            guard let command = Self.command(for: words[index]) else { continue }
            guard Self.isAllowed(command, in: context) else { rejection = .state; continue }

            let isolated = newIndices.count == 1 || (index == words.count - 1 && precededBySilence)
            guard isolated else { rejection = .notIsolated; continue }

            if let lastFireTime, time - lastFireTime < Self.cooldown { rejection = .cooldown; continue }
            if command == .stop, let recordingStartTime, time - recordingStartTime < Self.minimumRecordingAge { rejection = .minAge; continue }

            lastFireTime = time
            commandIndex = index
            retainedTail = []
            return VoiceCommandEvaluation(command: command, rejection: nil, words: words, newIndices: newIndices,
                                          consumedBefore: consumedBefore, consumedAfter: words.count)
        }
        return VoiceCommandEvaluation(command: nil, rejection: rejection, words: words, newIndices: newIndices,
                                      consumedBefore: consumedBefore, consumedAfter: words.count)
    }

    public mutating func noteRecordingStarted(at time: TimeInterval) {
        recordingStartTime = time
    }

    /// Words spoken after the accepted command word. The command word is located by its position, so a revision
    /// of its spelling keeps the tail. When the transcript no longer reaches past it, the last non-empty tail is kept.
    var wordsAfterCommand: [String] {
        let tail = currentTail
        return tail.isEmpty ? retainedTail : tail
    }

    private var currentTail: [String] {
        guard let commandIndex, consumedWords.count > commandIndex + 1 else { return [] }
        return Array(consumedWords[(commandIndex + 1)...])
    }

    private mutating func retainCurrentTail() {
        let tail = currentTail
        if !tail.isEmpty { retainedTail = tail }
    }

    /// Clears the consumed words for a new recognition task. Keeps the cooldown timestamp.
    public mutating func resetTranscript() {
        consumedWords = []
        commandIndex = nil
        retainedTail = []
    }

    public mutating func reset() {
        consumedWords = []
        lastFireTime = nil
        commandIndex = nil
        retainedTail = []
    }

    static func isAllowed(_ command: VoiceCommand, in context: VoiceContext) -> Bool {
        switch (command, context) {
        case (.start, .idle), (.start, .review), (.start, .idleWithClip): return true
        case (.stop, .recording): return true
        case (.replay, .review), (.replay, .idleWithClip): return true
        default: return false
        }
    }

    private static func command(for word: String) -> VoiceCommand? {
        switch word {
        case "ready": return .start
        case "ok": return .stop
        case "replay", "play": return .replay
        default: return nil
        }
    }

    /// Lowercases, strips punctuation, and keeps a decimal point between digits so "0.5" survives.
    static func normalizedWords(from transcript: String) -> [String] {
        let characters = Array(transcript.lowercased())
        var stripped = ""
        for (index, character) in characters.enumerated() {
            let isDecimalPoint = character == "." && index > 0 && index + 1 < characters.count
                && characters[index - 1].isNumber && characters[index + 1].isNumber
            if !character.isPunctuation || isDecimalPoint { stripped.append(character) }
        }
        return stripped.split(whereSeparator: { $0.isWhitespace }).map { word in
            word == "okay" ? "ok" : String(word)
        }
    }
}

/// Reads the speed from the words spoken after "replay", e.g. "point ten speed" or "two times".
public enum ReplaySpeedParser {
    public static let rateRange: ClosedRange<Double> = 0.1...2.0
    /// Speed used by "replay" when no speed phrase is spoken.
    public static let defaultRate: Float = 0.5
    /// After "replay" the clip waits for the speed words. The wait restarts whenever new words are recognized,
    /// and never runs longer than `maxWait` from the command.
    public static let quietPeriod: TimeInterval = 0.8
    public static let maxWait: TimeInterval = 3.0

    private static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
    ]

    private static let namedRates: [String: Double] = [
        "half": 0.5, "quarter": 0.25, "double": 2.0, "normal": 1.0, "regular": 1.0,
    ]

    /// The first speed phrase in `words`, or nil when none is heard or it falls outside `rateRange`.
    public static func rate(from words: [String]) -> Float? {
        let tokens = splitGluedPoint(VoiceCommandMatcher.normalizedWords(from: words.joined(separator: " ")))
        for index in tokens.indices {
            guard let value = speed(at: index, in: tokens) else { continue }
            return rateRange.contains(value) ? Float(value) : nil
        }
        return nil
    }

    /// The recognizer sometimes joins "point" and the number into one word ("point10"). Split it back apart.
    static func splitGluedPoint(_ tokens: [String]) -> [String] {
        tokens.flatMap { token -> [String] in
            guard token.hasPrefix("point"), token.count > 5 else { return [token] }
            return ["point", String(token.dropFirst(5))]
        }
    }

    private static func speed(at index: Int, in tokens: [String]) -> Double? {
        let token = tokens[index]
        if token == "point" {
            var digits = ""
            var next = index + 1
            while next < tokens.count, let part = digitString(tokens[next]) {
                digits += part
                next += 1
            }
            guard !digits.isEmpty else { return nil }
            return Double("0." + digits)
        }
        if let rate = namedRates[token] { return rate }
        if let value = number(token) { return value }
        if token.hasSuffix("x"), let value = number(String(token.dropLast())) { return value }
        return nil
    }

    private static func digitString(_ token: String) -> String? {
        if let value = numberWords[token] { return String(value) }
        return isAllDigits(token) ? token : nil
    }

    private static func number(_ token: String) -> Double? {
        if let value = numberWords[token] { return Double(value) }
        guard token.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil else { return nil }
        return Double(token)
    }

    private static func isAllDigits(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
