import AVFoundation
import Foundation
import Speech

/// Listens on-device for "ready", "ok", "replay", and "play" (an alias for "replay"). All methods and callbacks run on the main queue.
public final class VoiceCommandListener {
    public enum State: Equatable {
        case idle, listening, denied, unavailable
    }

    public var onCommand: (VoiceCommand) -> Void = { _ in }
    /// Called on every recognition result, before `onCommand`, with the words spoken after the latest command word.
    public var onWordsAfterCommand: ([String]) -> Void = { _ in }
    public var onStateChange: (State) -> Void = { _ in }

    public private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            onStateChange(state)
        }
    }

    private static let recycleInterval: TimeInterval = 50
    private static let restartDelay: TimeInterval = 0.3

    private var recognizer: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var matcher = VoiceCommandMatcher()
    private var context: () -> VoiceContext = { .idle }
    private var generation = 0
    private var isEnabled = false
    private var restartWork: DispatchWorkItem?
    private var recycleTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    public init() {}

    public func requestAuthorization(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speechStatus in
            guard speechStatus == .authorized else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    public func start(context: @escaping () -> VoiceContext) {
        guard !isEnabled else { return }
        self.context = context

        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AVAudioApplication.shared.recordPermission == .granted else {
            state = .denied
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.supportsOnDeviceRecognition else {
            state = .unavailable
            return
        }
        self.recognizer = recognizer

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
            )
            try session.setActive(true)
            matcher.reset()
            isEnabled = true
            try startRecognition()
        } catch {
            print("Voice control failed to start: \(error)")
            isEnabled = false
            teardownRecognition(stopEngine: true)
            state = .unavailable
            return
        }

        addObservers()
        recycleTimer = Timer.scheduledTimer(withTimeInterval: Self.recycleInterval, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleRestart() }
        }
    }

    public func stop() {
        let wasEnabled = isEnabled
        isEnabled = false
        restartWork?.cancel()
        restartWork = nil
        recycleTimer?.invalidate()
        recycleTimer = nil
        removeObservers()
        teardownRecognition(stopEngine: true)
        if wasEnabled {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        state = .idle
    }

    /// Tells the matcher when recording began so that "ok" is ignored for a moment after start.
    public func noteRecordingStarted() {
        let now = ProcessInfo.processInfo.systemUptime
        matcher.noteRecordingStarted(at: now)
        #if DEBUG
        print("[VoiceDebug] recording started t=\(String(format: "%.2f", now))")
        #endif
    }

    private func startRecognition() throws {
        guard isEnabled, let recognizer else { return }
        generation += 1
        let token = generation
        matcher.resetTranscript()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        // Speed words are included so the recognizer favours them after "replay" (e.g. "point ten speed").
        request.contextualStrings = ["ready", "ok", "replay", "play", "point", "ten", "speed", "half", "quarter", "double", "times", "normal"]
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.inputs.map { $0.portName }.joined(separator: ",")
        print("Voice input tap installed: category=\(session.category.rawValue) route=[\(route)] tapSampleRate=\(format.sampleRate) sessionSampleRate=\(session.sampleRate)")

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handleRecognition(result: result, error: error, generation: token)
            }
        }
        state = .listening
    }

    private func teardownRecognition(stopEngine: Bool) {
        generation += 1
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        engine.inputNode.removeTap(onBus: 0)
        if stopEngine {
            engine.stop()
        }
    }

    private func scheduleRestart() {
        guard isEnabled, restartWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.restartWork = nil
            self?.restart(resetEngine: false)
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restartDelay, execute: work)
    }

    private func restart(resetEngine: Bool) {
        restartWork?.cancel()
        restartWork = nil
        teardownRecognition(stopEngine: resetEngine)
        guard isEnabled else { return }
        do {
            if resetEngine {
                try AVAudioSession.sharedInstance().setActive(true)
            }
            try startRecognition()
        } catch {
            print("Voice control failed to restart: \(error)")
            isEnabled = false
            teardownRecognition(stopEngine: true)
            state = .unavailable
        }
    }

    private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?, generation token: Int) {
        guard token == generation, isEnabled else { return }

        if let result {
            if let command = evaluate(result) {
                onCommand(command)
            }
            if result.isFinal {
                scheduleRestart()
                return
            }
        }
        if let error {
            print("Voice recognition ended: \(error.localizedDescription)")
            scheduleRestart()
        }
    }

    private func evaluate(_ result: SFSpeechRecognitionResult) -> VoiceCommand? {
        let transcription = result.bestTranscription
        let segments = transcription.segments
        var precededBySilence = false
        if let last = segments.last {
            if segments.count >= 2 {
                let previous = segments[segments.count - 2]
                let gap = last.timestamp - (previous.timestamp + previous.duration)
                precededBySilence = gap >= VoiceCommandMatcher.isolationGap
            } else {
                precededBySilence = last.timestamp >= VoiceCommandMatcher.isolationGap
            }
        }
        let currentContext = context()
        let now = ProcessInfo.processInfo.systemUptime
        print("[VoiceCmd] recognized partial=\"\(transcription.formattedString)\" final=\(result.isFinal)")
        let evaluation = matcher.evaluate(
            transcript: transcription.formattedString,
            context: currentContext,
            at: now,
            precededBySilence: precededBySilence
        )
        #if DEBUG
        let decision = evaluation.command.map { "\($0)" } ?? "rejected:\(evaluation.rejection?.rawValue ?? "?")"
        print("[VoiceDebug] t=\(String(format: "%.2f", now)) final=\(result.isFinal) words=\(evaluation.words) consumed=\(evaluation.consumedBefore)->\(evaluation.consumedAfter) new=\(evaluation.newIndices) precededBySilence=\(precededBySilence) context=\(currentContext) decision=\(decision)")
        #endif
        let outcome = evaluation.command.map { "accepted(\($0))" } ?? "rejected(\(evaluation.rejection?.rawValue ?? "none"))"
        print("[VoiceCmd] decision=\(outcome) tail=\(matcher.wordsAfterCommand) context=\(currentContext)")
        onWordsAfterCommand(matcher.wordsAfterCommand)
        return evaluation.command
    }

    private func addObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isEnabled else { return }
            self.restart(resetEngine: true)
        })
    }

    private func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    private func handleInterruption(_ notification: Notification) {
        guard isEnabled,
              let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            restartWork?.cancel()
            restartWork = nil
            teardownRecognition(stopEngine: true)
            state = .idle
        case .ended:
            restart(resetEngine: true)
        @unknown default:
            break
        }
    }
}
