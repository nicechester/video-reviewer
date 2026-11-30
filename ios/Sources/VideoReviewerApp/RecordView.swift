import SwiftUI
import AVFoundation
import UIKit

struct RecordView: View {
    @StateObject private var viewModel = RecordViewModel()

    var body: some View {
        NavigationStack {
            ZStack {
                CameraPreviewView(cameraManager: viewModel.cameraManager)
                    .ignoresSafeArea()

                VStack {
                    HStack {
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

                        Button {
                            viewModel.motionDetectionEnabled.toggle()
                        } label: {
                            Label("Auto", systemImage: "figure.walk.motion")
                                .font(.subheadline)
                                .foregroundStyle(viewModel.motionDetectionEnabled ? Color.cyan : Color.white)
                                .padding(8)
                                .background(Color.black.opacity(0.6), in: Capsule())
                        }
                        .disabled(!viewModel.motionSupported)

                        if viewModel.motionDetectionEnabled {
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

                    if viewModel.motionDetectionEnabled && !viewModel.isRecording {
                        Text("Waiting for motion...")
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
                ReviewView(session: session)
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
    @Published var availableFrameRates: [FrameRate] = [.fps30, .fps60]
    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published var canSwitchCamera = false
    @Published var recordingDuration = "00:00"
    @Published var finishedSession: VideoSession?
    @Published var motionDetectionEnabled = false {
        didSet { applyMotionSettings() }
    }
    @Published var motionSensitivity: MotionSensitivity = .medium {
        didSet { applyMotionSettings() }
    }
    @Published var motionSupported = true

    let cameraManager = CameraManager()
    private var recordingTimer: Timer?
    private var recordingStart: Date?
    private var configured = false
    private var autoStarted = false
    private var preferredFrameRate: FrameRate = .fps240
    private var isSyncingFrameRate = false

    func setup() {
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
        cameraManager.start()
        if motionDetectionEnabled {
            cameraManager.setMotionDetection(enabled: true, sensitivity: motionSensitivity)
        }
    }

    func stop() {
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
            setDisplayedFrameRate(applied)
            availableFrameRates = cameraManager.supportedFrameRates()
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
            if motionDetectionEnabled {
                cameraManager.setMotionDetection(enabled: true, sensitivity: motionSensitivity)
            }
        } catch {
            print("Camera frame rate error: \(error)")
        }
    }

    private func applyMotionSettings() {
        cameraManager.setMotionDetection(enabled: motionDetectionEnabled, sensitivity: motionSensitivity)
        UIApplication.shared.isIdleTimerDisabled = motionDetectionEnabled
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
            guard motionDetectionEnabled, !isRecording else { return }
            beginRecording(fromMotion: true)
        }
    }

    nonisolated func cameraManagerDidDetectMotionEnd(_ manager: CameraManager) {
        Task { @MainActor in
            if isRecording && autoStarted { endRecording() }
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let cameraManager: CameraManager

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer = cameraManager.previewLayer
        view.onTap = { cameraManager.focus(at: $0) }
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
    var onTap: ((CGPoint) -> Void)?
    private var focusIndicator: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap)))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
        // Sublayers don't inherit the screen scale; without this the preview is rendered at 1x and looks soft on Retina displays.
        previewLayer?.contentsScale = traitCollection.displayScale
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onTap?(point)
        showFocusIndicator(at: point)
    }

    private func showFocusIndicator(at point: CGPoint) {
        focusIndicator?.removeFromSuperview()
        let indicator = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        indicator.center = point
        indicator.layer.borderColor = UIColor.yellow.cgColor
        indicator.layer.borderWidth = 2
        indicator.alpha = 0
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
