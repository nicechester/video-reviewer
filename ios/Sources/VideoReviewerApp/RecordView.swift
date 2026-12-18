import SwiftUI
import AVFoundation
import Combine
import UIKit

enum TriggerMode: String, CaseIterable {
    case manual, motion, gesture, voice

    var label: String {
        switch self {
        case .manual: return "Manual"
        case .motion: return "Motion"
        case .gesture: return "Gesture"
        case .voice: return "Voice"
        }
    }
}

struct RecordView: View {
    @StateObject private var viewModel = RecordViewModel()

    var body: some View {
        NavigationStack {
            ZStack {
                CameraPreviewView(cameraManager: viewModel.cameraManager)
                    .ignoresSafeArea()

                VStack {
                    HStack {
                        if !viewModel.availableFrameRates.isEmpty {
                            Picker("FPS", selection: $viewModel.selectedFrameRate) {
                                ForEach(viewModel.availableFrameRates, id: \.self) { rate in
                                    Text("\(rate.rawValue) FPS").tag(rate)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(.white)
                            .disabled(viewModel.isRecording)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        }

                        Picker("Trigger", selection: $viewModel.triggerMode) {
                            ForEach(TriggerMode.allCases, id: \.self) { mode in
                                Text(mode.label)
                                    .tag(mode)
                                    .disabled((mode == .motion || mode == .gesture) && !viewModel.motionSupported)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.white)
                        .disabled(viewModel.isRecording)
                        .accessibilityLabel("Trigger mode")
                        .accessibilityIdentifier("triggerModePicker")
                        .padding(8)
                        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))

                        if viewModel.triggerMode == .motion {
                            Picker("Sensitivity", selection: $viewModel.motionSensitivity) {
                                ForEach(MotionSensitivity.allCases, id: \.self) { sensitivity in
                                    Text(sensitivity.rawValue.capitalized).tag(sensitivity)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        }

                        Spacer()

                        Button(action: viewModel.switchCamera) {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.title3)
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(Color.black.opacity(0.6), in: Circle())
                        }
                        .disabled(viewModel.isRecording || !viewModel.canSwitchCamera)
                        .accessibilityLabel("Switch camera")
                        .accessibilityValue(viewModel.cameraPosition == .front ? "Front camera" : "Back camera")
                        .accessibilityHint("Switches between the front and back camera. Unavailable while recording.")
                        .accessibilityIdentifier("switchCameraButton")
                    }
                    .padding()

                    Spacer()

                    if viewModel.isRecording {
                        Text(viewModel.recordingDuration)
                            .font(.system(.title, design: .monospaced))
                            .foregroundStyle(.red)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if viewModel.triggerMode == .motion && !viewModel.isRecording {
                        Text("Waiting for motion...")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if viewModel.triggerMode == .gesture {
                        Text(viewModel.handStatusText)
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityIdentifier("handStatus")
                    }

                    if let voiceStatus = viewModel.voiceStatusText {
                        Text(voiceStatus)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    }

                    Button(action: viewModel.toggleRecording) {
                        Circle()
                            .fill(viewModel.isRecording ? .red : .white)
                            .frame(width: 70, height: 70)
                            .overlay {
                                if viewModel.isRecording {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(.white)
                                        .frame(width: 24, height: 24)
                                }
                            }
                    }
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Record")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { viewModel.setup() }
            .onDisappear { viewModel.stop() }
            // After a recording is saved, open its replay automatically.
            .navigationDestination(item: $viewModel.finishedSession) { session in
                let automatic = viewModel.triggerMode == .voice || viewModel.triggerMode == .gesture
                ReviewView(
                    session: session,
                    onReady: viewModel.triggerMode == .voice ? { viewModel.resumeFromReview() } : nil,
                    onFinished: automatic ? { viewModel.returnFromReview() } : nil,
                    automatic: automatic,
                    initialRate: viewModel.replayRate
                )
            }
        }
    }
}

@MainActor
final class RecordViewModel: ObservableObject {
    @Published var isRecording = false
    @Published var selectedFrameRate: FrameRate = .fps240 {
        didSet {
            guard !isSyncingFrameRate, !isRecording else { return }
            preferredFrameRate = selectedFrameRate
            guard configured else { return }
            reconfigureCamera()
        }
    }
    @Published var availableFrameRates: [FrameRate] = []
    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published var canSwitchCamera = false
    @Published var recordingDuration = "00:00"
    @Published var finishedSession: VideoSession?
    @Published var triggerMode: TriggerMode = .manual {
        didSet { applyTriggerMode() }
    }
    @Published var motionSensitivity: MotionSensitivity = .medium {
        didSet {
            if triggerMode == .motion {
                cameraManager.setMotionDetection(enabled: true, sensitivity: motionSensitivity)
            }
        }
    }
    @Published var motionSupported = true
    @Published var voiceState: VoiceCommandListener.State = .idle
    @Published var handObservation: HandObservation?

    /// Debug readout for gesture mode: what the hand looks like and how big it is in the frame.
    var handStatusText: String {
        guard let observation = handObservation, let size = observation.relativeSize else { return "No hand" }
        let percent = Int((size * 100).rounded())
        let ratios = (observation.fingerRatios ?? []).map { String(format: "%.2f", Double($0)) }.joined(separator: " ")
        let label: String
        switch observation.gesture {
        case .openPalm?: label = "Open palm"
        case .fist?: label = "Fist"
        case .thumbsUp?: label = "Thumbs up"
        case nil: label = "Hand"
        }
        let thumb = observation.thumbRatio.map { String(format: "%.2f", Double($0)) } ?? "-"
        return "\(label) · size \(percent)%\nindex middle ring little: \(ratios) thumb: \(thumb)"
    }

    let cameraManager = CameraManager()
    private let voiceListener = VoiceCommandListener()
    private var recordingTimer: Timer?
    private var recordingStart: Date?
    private var configured = false
    private var autoStarted = false
    private var pendingAutoStart = false
    private var preferredFrameRate: FrameRate = .fps240
    private var isSyncingFrameRate = false
    private var isViewVisible = false
    private var cancellables = Set<AnyCancellable>()
    /// The newest saved clip, when its video file exists. "replay" opens it.
    private var lastClip: VideoSession?
    /// The playback speed spoken with "replay", applied when the clip opens. Nil means the default speed.
    var replayRate: Float?
    private var pendingCameraReplay: DispatchWorkItem?
    private var replayRequestedAt: Date?
    private var replayTail: [String] = []

    var voiceStatusText: String? {
        switch voiceState {
        case .idle:
            return nil
        case .listening:
            return isRecording ? "Say \"ok\" to stop" : "Say \"ready\" to start"
        case .denied:
            return "Microphone/Speech access denied"
        case .unavailable:
            return "Voice unavailable on this device"
        }
    }

    init() {
        voiceListener.onStateChange = { [weak self] state in
            self?.voiceState = state
        }
        voiceListener.onCommand = { [weak self] command in
            guard let self else { return }
            switch command {
            case .start:
                guard self.triggerMode == .voice, !self.isRecording, self.finishedSession == nil else { return }
                self.cancelCameraReplay()
                self.beginRecording(fromMotion: false)
            case .stop:
                guard self.triggerMode == .voice, self.isRecording else { return }
                self.endRecording()
            case .replay:
                guard self.triggerMode == .voice, !self.isRecording, self.isViewVisible,
                      self.finishedSession == nil, self.lastClip != nil else { return }
                if self.replayRequestedAt == nil { self.replayRequestedAt = Date() }
                self.scheduleCameraReplay()
            }
        }
        voiceListener.onWordsAfterCommand = { [weak self] words in
            guard let self else { return }
            self.replayTail = words
            if self.pendingCameraReplay != nil { self.scheduleCameraReplay() }
        }
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.voiceListener.stop() }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.triggerMode == .voice, self.isViewVisible else { return }
                    self.startVoiceListening()
                }
            }
            .store(in: &cancellables)
    }

    func setup() {
        isViewVisible = true
        refreshLastClip()
        cameraManager.delegate = self
        if !configured {
            try? cameraManager.configure(frameRate: selectedFrameRate)
            availableFrameRates = cameraManager.supportedFrameRates()
            // Fall back to the fastest supported rate if the default isn't available on this device.
            if !availableFrameRates.contains(selectedFrameRate), let fastest = availableFrameRates.max(by: { $0.rawValue < $1.rawValue }) {
                setDisplayedFrameRate(fastest)
                try? cameraManager.configure(frameRate: fastest)
            }
            motionSupported = cameraManager.motionDetectionSupported
            canSwitchCamera = cameraManager.canSwitchCamera
            cameraPosition = cameraManager.currentPosition
            configured = true
        }
        cameraManager.start { [weak self] in
            Task { @MainActor in
                guard let self, self.pendingAutoStart else { return }
                self.pendingAutoStart = false
                guard self.isViewVisible, self.triggerMode == .voice, !self.isRecording else { return }
                self.beginRecording(fromMotion: false)
            }
        }
        if triggerMode != .manual {
            applyTriggerMode()
        }
    }

    /// Called when the user says "ready" on the review screen. Recording restarts once the camera is running.
    func resumeFromReview() {
        pendingAutoStart = true
        finishedSession = nil
        replayRate = nil
    }

    /// Called when the clip ends after "replay" from the camera. Returns to the camera without starting a recording.
    func returnFromReview() {
        finishedSession = nil
        replayRate = nil
        pendingAutoStart = false
    }

    private func refreshLastClip() {
        guard let latest = VideoStorageManager.shared.loadSessions().first,
              FileManager.default.fileExists(atPath: VideoStorageManager.shared.videoURL(for: latest).path) else {
            lastClip = nil
            return
        }
        lastClip = latest
    }

    /// Thumbs up opens the last saved clip at the default speed. The review screen autoplays it and returns to the camera.
    private func replayLastClip() {
        guard let clip = lastClip else { return }
        replayRate = nil
        finishedSession = clip
    }

    /// Waits for the speed words after "replay", then opens the last clip. The wait mirrors ReviewView.scheduleReplay.
    private func scheduleCameraReplay() {
        pendingCameraReplay?.cancel()
        let waited = Date().timeIntervalSince(replayRequestedAt ?? Date())
        let delay = min(ReplaySpeedParser.quietPeriod, max(0, ReplaySpeedParser.maxWait - waited))
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingCameraReplay = nil
            self.replayRequestedAt = nil
            guard self.triggerMode == .voice, !self.isRecording, self.isViewVisible,
                  self.finishedSession == nil, let clip = self.lastClip else { return }
            self.replayRate = ReplaySpeedParser.rate(from: self.replayTail) ?? ReplaySpeedParser.defaultRate
            self.voiceListener.stop()
            self.finishedSession = clip
        }
        pendingCameraReplay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelCameraReplay() {
        pendingCameraReplay?.cancel()
        pendingCameraReplay = nil
        replayRequestedAt = nil
    }

    func stop() {
        isViewVisible = false
        pendingAutoStart = false
        cancelCameraReplay()
        voiceListener.stop()
        cameraManager.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func toggleRecording() {
        if isRecording {
            endRecording()
        } else {
            beginRecording(fromMotion: false)
        }
    }

    private func beginRecording(fromMotion: Bool) {
        let url = VideoStorageManager.shared.newRecordingURL()
        cameraManager.startRecording(to: url)
        startTimer()
        isRecording = true
        autoStarted = fromMotion
        voiceListener.noteRecordingStarted()
    }

    private func endRecording() {
        cameraManager.stopRecording()
        stopTimer()
        isRecording = false
        autoStarted = false
    }

    func switchCamera() {
        guard !isRecording, canSwitchCamera else { return }
        do {
            let applied = try cameraManager.switchCamera(preferred: preferredFrameRate)
            availableFrameRates = cameraManager.supportedFrameRates()
            setDisplayedFrameRate(applied)
            cameraPosition = cameraManager.currentPosition
            motionSupported = cameraManager.motionDetectionSupported
        } catch {
            print("Camera switch error: \(error)")
        }
    }

    private func setDisplayedFrameRate(_ rate: FrameRate) {
        isSyncingFrameRate = true
        selectedFrameRate = rate
        isSyncingFrameRate = false
    }

    private func reconfigureCamera() {
        do {
            try cameraManager.configure(frameRate: selectedFrameRate)
            if triggerMode == .motion {
                cameraManager.setMotionDetection(enabled: true, sensitivity: motionSensitivity)
            }
        } catch {
            print("Camera frame rate error: \(error)")
        }
    }

    private func applyTriggerMode() {
        cameraManager.setMotionDetection(enabled: triggerMode == .motion, sensitivity: motionSensitivity)
        cameraManager.setGestureDetection(enabled: triggerMode == .gesture)
        switch triggerMode {
        case .manual, .motion, .gesture:
            voiceListener.stop()
        case .voice:
            startVoiceListening()
        }
        handObservation = nil
        UIApplication.shared.isIdleTimerDisabled = triggerMode != .manual
    }

    private func startVoiceListening() {
        voiceListener.requestAuthorization { [weak self] granted in
            guard let self, self.triggerMode == .voice, self.isViewVisible else { return }
            if granted {
                self.voiceListener.start(context: { [weak self] in
                    guard let self else { return .idle }
                    return self.isRecording ? .recording : (self.lastClip != nil ? .idleWithClip : .idle)
                })
            } else {
                self.triggerMode = .manual
                self.voiceState = .denied
            }
        }
    }

    private func startTimer() {
        recordingStart = Date()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.recordingStart else { return }
                let elapsed = Int(Date().timeIntervalSince(start))
                self.recordingDuration = String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
            }
        }
    }

    private func stopTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        recordingDuration = "00:00"
    }
}

extension RecordViewModel: CameraManagerDelegate {
    nonisolated func cameraManager(_ manager: CameraManager, didFinishRecordingTo url: URL) {
        Task { @MainActor in
            let session = VideoSession(name: "Recording \(Date().formatted(date: .abbreviated, time: .shortened))", sport: "General", videoFileName: url.lastPathComponent)
            try? VideoStorageManager.shared.saveSession(session)
            lastClip = session
            replayRate = nil
            finishedSession = session
        }
    }

    nonisolated func cameraManager(_ manager: CameraManager, didFailWithError error: Error) {
        print("Recording error: \(error)")
        Task { @MainActor in
            stopTimer()
            isRecording = false
            autoStarted = false
        }
    }

    nonisolated func cameraManagerDidDetectMotionStart(_ manager: CameraManager) {
        Task { @MainActor in
            guard triggerMode == .motion, !isRecording else { return }
            beginRecording(fromMotion: true)
        }
    }

    nonisolated func cameraManagerDidDetectMotionEnd(_ manager: CameraManager) {
        Task { @MainActor in
            if isRecording && autoStarted { endRecording() }
        }
    }

    nonisolated func cameraManager(_ manager: CameraManager, didDetectGesture gesture: HandGesture) {
        Task { @MainActor in
            guard triggerMode == .gesture, isViewVisible, finishedSession == nil else { return }
            switch gesture {
            case .openPalm:
                if !isRecording { beginRecording(fromMotion: false) }
            case .fist:
                if isRecording { endRecording() }
            case .thumbsUp:
                if !isRecording { replayLastClip() }
            }
        }
    }

    nonisolated func cameraManager(_ manager: CameraManager, didObserveHand observation: HandObservation) {
        Task { @MainActor in
            guard triggerMode == .gesture else { return }
            handObservation = observation
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let cameraManager: CameraManager

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer = cameraManager.previewLayer
        view.onTap = { cameraManager.focus(at: $0) }
        view.onLayout = { cameraManager.updatePreviewRotation() }
        view.currentZoom = { cameraManager.zoomFactor }
        view.onPinch = { cameraManager.setZoom($0) }
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {}
}

class PreviewContainerView: UIView {
    var previewLayer: AVCaptureVideoPreviewLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let previewLayer {
                layer.addSublayer(previewLayer)
            }
        }
    }
    var onTap: ((CGPoint) -> Bool)?
    /// Called when the view lays out, which is when the screen may have rotated.
    var onLayout: (() -> Void)?
    var onPinch: ((CGFloat) -> Void)?
    var currentZoom: (() -> CGFloat)?
    private var zoomBase: CGFloat = 1
    private var focusIndicator: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap)))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch)))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
        // Sublayers don't inherit the screen scale; without this the preview is rendered at 1x and looks soft on Retina displays.
        previewLayer?.contentsScale = traitCollection.displayScale
        onLayout?()
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        guard onTap?(point) == true else { return }
        showFocusIndicator(at: point)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            zoomBase = currentZoom?() ?? 1
        case .changed:
            onPinch?(zoomBase * gesture.scale)
        default:
            break
        }
    }

    private func showFocusIndicator(at point: CGPoint) {
        focusIndicator?.removeFromSuperview()
        let indicator = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        indicator.center = point
        indicator.layer.borderColor = UIColor.yellow.cgColor
        indicator.layer.borderWidth = 2
        indicator.alpha = 0
        indicator.isUserInteractionEnabled = false
        indicator.accessibilityElementsHidden = true
        addSubview(indicator)
        focusIndicator = indicator

        UIView.animate(withDuration: 0.15, animations: {
            indicator.alpha = 1
            indicator.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        }) { _ in
            UIView.animate(withDuration: 0.3, delay: 0.5) {
                indicator.alpha = 0
            } completion: { _ in
                indicator.removeFromSuperview()
            }
        }
    }
}
