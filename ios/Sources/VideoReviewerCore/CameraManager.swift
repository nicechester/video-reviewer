import AVFoundation
import CoreMotion
import UIKit

public enum FrameRate: Int, CaseIterable {
    case fps30 = 30, fps60 = 60, fps120 = 120, fps240 = 240
}

/// Picks the frame rate to apply: `preferred` if supported, otherwise the highest supported rate at or below it,
/// otherwise the lowest supported rate. An empty `supported` list carries no information, so `preferred` is returned unchanged.
public func resolveFrameRate(preferred: FrameRate, supported: [FrameRate]) -> FrameRate {
    guard !supported.isEmpty else { return preferred }
    if supported.contains(preferred) { return preferred }
    if let lower = supported.filter({ $0.rawValue <= preferred.rawValue }).max(by: { $0.rawValue < $1.rawValue }) {
        return lower
    }
    return supported.min(by: { $0.rawValue < $1.rawValue }) ?? preferred
}

public protocol CameraManagerDelegate: AnyObject {
    func cameraManager(_ manager: CameraManager, didFinishRecordingTo url: URL)
    func cameraManager(_ manager: CameraManager, didFailWithError error: Error)
    func cameraManagerDidDetectMotionStart(_ manager: CameraManager)
    func cameraManagerDidDetectMotionEnd(_ manager: CameraManager)
    func cameraManager(_ manager: CameraManager, didDetectGesture gesture: HandGesture)
    func cameraManager(_ manager: CameraManager, didObserveHand observation: HandObservation)
}

extension CameraManagerDelegate {
    public func cameraManagerDidDetectMotionStart(_ manager: CameraManager) {}
    public func cameraManagerDidDetectMotionEnd(_ manager: CameraManager) {}
    public func cameraManager(_ manager: CameraManager, didDetectGesture gesture: HandGesture) {}
    public func cameraManager(_ manager: CameraManager, didObserveHand observation: HandObservation) {}
}

public final class CameraManager: NSObject {
    public weak var delegate: CameraManagerDelegate?
    public private(set) var isRecording = false
    public private(set) var motionDetectionSupported = true
    public private(set) var currentPosition: AVCaptureDevice.Position = .back

    /// Some devices report a videoMaxZoomFactor of 100+, which is unusable for handheld video.
    static let zoomCap: CGFloat = 10.0

    public var canSwitchCamera: Bool {
        device(at: .front) != nil && device(at: .back) != nil
    }

    public var maxZoomFactor: CGFloat {
        guard let device = currentDevice else { return 1 }
        return min(device.activeFormat.videoMaxZoomFactor, Self.zoomCap)
    }

    public var minZoomFactor: CGFloat {
        guard let device = currentDevice else { return 1 }
        return minimumZoom(of: device)
    }

    public var zoomFactor: CGFloat {
        currentDevice?.videoZoomFactor ?? 1
    }

    public var supportsZoom: Bool {
        maxZoomFactor > minZoomFactor
    }

    private let session = AVCaptureSession()
    private var videoOutput: AVCaptureMovieFileOutput?
    private var videoDataOutput: AVCaptureVideoDataOutput?
    private var currentDevice: AVCaptureDevice?
    private var subjectAreaObserver: NSObjectProtocol?

    private let motionQueue = DispatchQueue(label: "motion.analysis", qos: .utility)
    private var motionDetector = MotionDetector()
    private var motionTrigger = MotionTrigger(config: .default, threshold: MotionSensitivity.medium.threshold)
    private var lastAnalysisTime: TimeInterval?
    private var motionEnabled = false
    private var motionSensitivity: MotionSensitivity = .medium

    private var gestureEnabled = false
    private var gestureTracker = GestureHoldTracker()

    public lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }()

    deinit {
        tearDownSubjectAreaObserver()
    }

    public func configure(frameRate: FrameRate = .fps60) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Stop AVCaptureSession from reconfiguring the shared AVAudioSession, which would break the voice listener's audio input.
        session.automaticallyConfiguresApplicationAudioSession = false

        // .inputPriority lets device.activeFormat decide resolution; a fixed preset would override it.
        session.sessionPreset = .inputPriority
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        videoDataOutput = nil

        guard let device = device(at: currentPosition) else {
            throw CameraError.deviceNotFound
        }
        tearDownSubjectAreaObserver()
        currentDevice = device

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        let output = AVCaptureMovieFileOutput()
        guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
        session.addOutput(output)
        videoOutput = output
        applyConnectionSettings()
        startTrackingOrientation()

        let dataOutput = AVCaptureVideoDataOutput()
        dataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        dataOutput.alwaysDiscardsLateVideoFrames = true
        if session.canAddOutput(dataOutput) {
            session.addOutput(dataOutput)
            videoDataOutput = dataOutput
        } else {
            motionDetectionSupported = false
        }

        try configureFrameRate(frameRate, for: device)

        if !isRecording {
            resetZoom()
            resetFocusToContinuous()
        }
    }

    public func switchCamera(preferred: FrameRate) throws -> FrameRate {
        guard !isRecording else { throw CameraError.recordingInProgress }

        let target: AVCaptureDevice.Position = currentPosition == .front ? .back : .front
        guard let newDevice = device(at: target) else { throw CameraError.deviceNotFound }
        let newInput = try AVCaptureDeviceInput(device: newDevice)
        let oldInput = session.inputs.first

        session.beginConfiguration()
        if let oldInput { session.removeInput(oldInput) }
        guard session.canAddInput(newInput) else {
            if let oldInput, session.canAddInput(oldInput) { session.addInput(oldInput) }
            session.commitConfiguration()
            throw CameraError.cannotAddInput
        }
        session.addInput(newInput)

        let applied = resolveFrameRate(preferred: preferred, supported: supportedFrameRates(of: newDevice))
        do {
            try configureFrameRate(applied, for: newDevice)
        } catch {
            session.removeInput(newInput)
            if let oldInput, session.canAddInput(oldInput) { session.addInput(oldInput) }
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()

        tearDownSubjectAreaObserver()
        currentDevice = newDevice
        currentPosition = target
        applyConnectionSettings()
        updatePreviewRotation()
        resetZoom()
        resetFocusToContinuous()

        if motionEnabled {
            let threshold = motionSensitivity.threshold
            motionQueue.async {
                self.motionDetector.reset()
                self.lastAnalysisTime = nil
                self.motionTrigger = MotionTrigger(config: .default, threshold: threshold)
            }
        }
        if gestureEnabled {
            motionQueue.async {
                self.gestureTracker.reset()
                self.lastAnalysisTime = nil
            }
        }
        return applied
    }

    public func setMotionDetection(enabled: Bool, sensitivity: MotionSensitivity) {
        guard enabled else {
            motionEnabled = false
            updateSampleBufferDelegate()
            return
        }
        guard motionDetectionSupported, videoDataOutput != nil else { return }

        motionEnabled = true
        motionSensitivity = sensitivity
        motionQueue.async {
            self.motionDetector.reset()
            self.motionTrigger = MotionTrigger(config: .default, threshold: sensitivity.threshold)
            self.lastAnalysisTime = nil
        }
        updateSampleBufferDelegate()
    }

    /// Looks for an open palm (starts recording) and a fist (stops recording) in the camera frames.
    public func setGestureDetection(enabled: Bool) {
        guard enabled else {
            gestureEnabled = false
            updateSampleBufferDelegate()
            return
        }
        guard motionDetectionSupported, videoDataOutput != nil else { return }

        gestureEnabled = true
        motionQueue.async {
            self.gestureTracker.reset()
            self.lastAnalysisTime = nil
        }
        updateSampleBufferDelegate()
    }

    /// Both motion and gesture analysis read the same data output, so it stays attached while either is on.
    private func updateSampleBufferDelegate() {
        guard let dataOutput = videoDataOutput else { return }
        if motionEnabled || gestureEnabled {
            dataOutput.setSampleBufferDelegate(self, queue: motionQueue)
        } else {
            dataOutput.setSampleBufferDelegate(nil, queue: nil)
        }
    }

    /// Vision needs the frame turned upright. The sensor frames are landscape, so portrait needs a quarter turn.
    private var visionOrientation: CGImagePropertyOrientation {
        switch deviceOrientation {
        case .landscapeLeft: return .up
        case .landscapeRight: return .down
        case .portraitUpsideDown: return .left
        default: return .right
        }
    }

    private func device(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    /// Recorded video is never mirrored. Automatic mirroring must be disabled first, or setting isVideoMirrored throws.
    private func applyConnectionSettings() {
        guard let connection = videoOutput?.connection(with: .video), connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = false
    }

    private func supports(_ fps: Float64, in format: AVCaptureDevice.Format) -> Bool {
        format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= fps && fps <= $0.maxFrameRate }
    }

    private func configureFrameRate(_ rate: FrameRate, for device: AVCaptureDevice) throws {
        let targetFPS = Float64(rate.rawValue)
        // Pick the highest-resolution format that supports the target rate.
        // device.formats is not sorted by quality, so `first(where:)` often yields a low-res format.
        guard let format = device.formats.filter({ supports(targetFPS, in: $0) }).max(by: {
            let a = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let b = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return Int(a.width) * Int(a.height) < Int(b.width) * Int(b.height)
        }) else { return }

        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(targetFPS))
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = frameDuration
        device.activeVideoMaxFrameDuration = frameDuration
    }

    public func start(completion: (() -> Void)? = nil) {
        guard !session.isRunning else {
            DispatchQueue.main.async { completion?() }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            self.session.startRunning()
            DispatchQueue.main.async { completion?() }
        }
    }

    public func stop() {
        guard session.isRunning else { return }
        DispatchQueue.global(qos: .userInitiated).async { self.session.stopRunning() }
    }

    public func setZoom(_ factor: CGFloat) {
        guard let device = currentDevice, supportsZoom else { return }
        let clamped = clampZoomFactor(factor, min: minZoomFactor, max: maxZoomFactor)
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = clamped
        resetMotionAnalysisIfEnabled()
    }

    @discardableResult
    public func focus(at point: CGPoint) -> Bool {
        guard let device = currentDevice else { return false }
        let focusPoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        do { try device.lockForConfiguration() } catch { return false }
        defer { device.unlockForConfiguration() }

        var applied = false
        if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
            device.focusPointOfInterest = focusPoint
            device.focusMode = .autoFocus
            applied = true
        }
        if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) {
            device.exposurePointOfInterest = focusPoint
            device.exposureMode = .autoExpose
            applied = true
        }
        guard applied else { return false }

        device.isSubjectAreaChangeMonitoringEnabled = true
        observeSubjectAreaChanges(of: device)
        resetMotionAnalysisIfEnabled()
        return true
    }

    public func resetFocusToContinuous() {
        restoreContinuousFocus()
        tearDownSubjectAreaObserver()
    }

    private func restoreContinuousFocus() {
        guard let device = currentDevice else { return }
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }

        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = false
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
    }

    private func observeSubjectAreaChanges(of device: AVCaptureDevice) {
        tearDownSubjectAreaObserver()
        subjectAreaObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.subjectAreaDidChangeNotification,
            object: device,
            queue: .main
        ) { [weak self] _ in
            self?.restoreContinuousFocus()
        }
    }

    private func tearDownSubjectAreaObserver() {
        if let subjectAreaObserver {
            NotificationCenter.default.removeObserver(subjectAreaObserver)
        }
        subjectAreaObserver = nil
    }

    private func resetZoom() {
        guard let device = currentDevice else { return }
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = minimumZoom(of: device)
    }

    private func minimumZoom(of device: AVCaptureDevice) -> CGFloat {
        if #available(iOS 18.0, *) {
            return device.minAvailableVideoZoomFactor
        }
        return 1
    }

    /// Zoom and focus changes can make the luma baseline jump; reset it so they don't register as motion.
    private func resetMotionAnalysisIfEnabled() {
        guard motionEnabled else { return }
        motionQueue.async {
            self.motionDetector.reset()
        }
    }

    public func startRecording(to url: URL) {
        guard let output = videoOutput, !isRecording else { return }
        applyRotation()
        output.startRecording(to: url, recordingDelegate: self)
        isRecording = true
    }

    /// The last usable device orientation. Flat or unknown readings keep this value.
    private var deviceOrientation: UIDeviceOrientation = .portrait
    private let motionManager = CMMotionManager()

    /// Starts following the phone's rotation from the accelerometer, as the reference project does.
    /// UIDevice.orientation was reported as portrait while the phone was held sideways, so it is not used.
    private func startTrackingOrientation() {
        guard motionManager.isAccelerometerAvailable, !motionManager.isAccelerometerActive else {
            applyRotation()
            return
        }
        motionManager.accelerometerUpdateInterval = 0.1
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let acceleration = data?.acceleration else { return }
            self?.deviceOrientationChanged(x: acceleration.x, y: acceleration.y)
        }
    }

    private func deviceOrientationChanged(x: Double, y: Double) {
        if abs(x) > abs(y) {
            deviceOrientation = x > 0 ? .landscapeRight : .landscapeLeft
        } else {
            deviceOrientation = y > 0 ? .portraitUpsideDown : .portrait
        }
        applyRotation()
    }

    /// Rotates the recording to match how the phone is held. Angles are measured from the camera's native
    /// orientation, where landscape left is 0 (the same mapping the reference project uses for capture).
    private func applyRotation() {
        let angle: CGFloat
        switch deviceOrientation {
        case .landscapeLeft: angle = 0
        case .landscapeRight: angle = 180
        case .portraitUpsideDown: angle = 270
        default: angle = 90
        }
        guard let connection = videoOutput?.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    /// Rotates the live preview to match the screen, which follows the interface orientation rather than the
    /// phone's. Call this when the preview lays out. The reference project does the same.
    public func updatePreviewRotation() {
        let interface = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation ?? .portrait
        var angle: CGFloat
        switch interface {
        case .landscapeLeft: angle = 0
        case .landscapeRight: angle = 180
        case .portraitUpsideDown: angle = 270
        default: angle = 90
        }
        // In landscape the rear camera's preview is a half turn from the front camera's, so it takes the other angle.
        if currentPosition == .back, interface == .landscapeLeft || interface == .landscapeRight {
            angle = (angle + 180).truncatingRemainder(dividingBy: 360)
        }
        guard let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    public func stopRecording() {
        guard isRecording else { return }
        videoOutput?.stopRecording()
    }

    public func supportedFrameRates() -> [FrameRate] {
        guard let device = currentDevice else { return [.fps30] }
        return supportedFrameRates(of: device)
    }

    private func supportedFrameRates(of device: AVCaptureDevice) -> [FrameRate] {
        FrameRate.allCases.filter { rate in
            device.formats.contains { supports(Float64(rate.rawValue), in: $0) }
        }
    }
}

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        isRecording = false
        if let error { delegate?.cameraManager(self, didFailWithError: error) }
        else { delegate?.cameraManager(self, didFinishRecordingTo: url) }
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        if let last = lastAnalysisTime, time - last < MotionTriggerConfig.default.analysisInterval { return }
        lastAnalysisTime = time

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if gestureEnabled {
            analyzeGesture(in: pixelBuffer, at: time)
        } else if motionEnabled {
            analyzeMotion(in: pixelBuffer, at: time)
        }
    }

    private func analyzeMotion(in pixelBuffer: CVPixelBuffer, at time: TimeInterval) {
        let step = max(1, min(CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer)) / 120)
        guard let luma = sampleLuma(from: pixelBuffer, step: step) else { return }

        let score = motionDetector.score(current: luma)
        switch motionTrigger.process(score: score, at: time, isRecording: isRecording) {
        case .none:
            break
        case .startRecording:
            delegate?.cameraManagerDidDetectMotionStart(self)
        case .stopRecording:
            delegate?.cameraManagerDidDetectMotionEnd(self)
        }
    }

    private func analyzeGesture(in pixelBuffer: CVPixelBuffer, at time: TimeInterval) {
        let reading = HandPoseDetector.read(pixelBuffer, orientation: visionOrientation)
        let gesture = reading.flatMap { HandGestureClassifier.classify($0.landmarks) }
        let observation = HandObservation(
            gesture: gesture,
            relativeSize: reading.map { $0.landmarks.size / $0.frameSize.height },
            fingerRatios: reading.map { HandGestureClassifier.fingerRatios($0.landmarks) },
            thumbRatio: reading.flatMap { HandGestureClassifier.thumbRatio($0.landmarks) }
        )
        delegate?.cameraManager(self, didObserveHand: observation)

        if let fired = gestureTracker.process(gesture, at: time) {
            delegate?.cameraManager(self, didDetectGesture: fired)
        }
    }
}

public enum CameraError: Error {
    case deviceNotFound, cannotAddInput, cannotAddOutput, recordingInProgress
}
