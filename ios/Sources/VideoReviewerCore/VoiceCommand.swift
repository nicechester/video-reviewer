import Foundation

public enum VoiceCommand: Equatable {
    case start, stop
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

    public init() {}

    /// Evaluates only the words past the consumed index. `precededBySilence` describes the newest word.
    public mutating func process(transcript: String, isRecording: Bool, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommand? {
        evaluate(transcript: transcript, isRecording: isRecording, at: time, precededBySilence: precededBySilence).command
    }

    mutating func evaluate(transcript: String, isRecording: Bool, at time: TimeInterval, precededBySilence: Bool) -> VoiceCommandEvaluation {
        let words = Self.normalizedWords(from: transcript)
        let consumedBefore = consumedWords.count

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
            guard command == .start ? !isRecording : isRecording else { rejection = .state; continue }

            let isolated = newIndices.count == 1 || (index == words.count - 1 && precededBySilence)
            guard isolated else { rejection = .notIsolated; continue }

            if let lastFireTime, time - lastFireTime < Self.cooldown { rejection = .cooldown; continue }
            if command == .stop, let recordingStartTime, time - recordingStartTime < Self.minimumRecordingAge { rejection = .minAge; continue }

            lastFireTime = time
            return VoiceCommandEvaluation(command: command, rejection: nil, words: words, newIndices: newIndices,
                                          consumedBefore: consumedBefore, consumedAfter: words.count)
        }
        return VoiceCommandEvaluation(command: nil, rejection: rejection, words: words, newIndices: newIndices,
                                      consumedBefore: consumedBefore, consumedAfter: words.count)
    }

    public mutating func noteRecordingStarted(at time: TimeInterval) {
        recordingStartTime = time
    }

    /// Clears the consumed words for a new recognition task. Keeps the cooldown timestamp.
    public mutating func resetTranscript() {
        consumedWords = []
    }

    public mutating func reset() {
        consumedWords = []
        lastFireTime = nil
    }

    private static func command(for word: String) -> VoiceCommand? {
        switch word {
        case "ready": return .start
        case "ok": return .stop
        default: return nil
        }
    }

    private static func normalizedWords(from transcript: String) -> [String] {
        let stripped = String(transcript.lowercased().filter { !$0.isPunctuation })
        return stripped.split(whereSeparator: { $0.isWhitespace }).map { word in
            word == "okay" ? "ok" : String(word)
        }
    }
}
