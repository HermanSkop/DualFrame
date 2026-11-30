import Foundation
import AVFoundation
import CoreImage
import UIKit

/// Manages a single `AVCaptureSession` driving:
/// 1. Full-resolution native `AVCaptureVideoPreviewLayer` live feed.
/// 2. High-resolution photo capture via `AVCapturePhotoOutput`.
/// 3. Continuous high-quality video+audio recording via `AVCaptureMovieFileOutput`.
/// 4. Optical/Lossless 1x and 2x zoom control on iPhone 16 Fusion camera.
public final class CameraService: NSObject, @unchecked Sendable {
    public let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.dualframe.camera.sessionQueue", qos: .userInteractive)

    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()

    private var currentVideoInput: AVCaptureDeviceInput?
    private var currentAudioInput: AVCaptureDeviceInput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var captureAngleObservation: NSKeyValueObservation?

    private let captureService = CaptureService()

    private var isConfigured = false
    private var currentPosition: CameraPosition = .rear
    private var currentRotationAngle: CGFloat = 90.0
    private var currentZoomFactor: CGFloat = 1.0

    /// Callback invoked when session interruption or runtime errors occur.
    public var onSessionInterruptionChanged: (@Sendable (Bool, String?) -> Void)?

    public override init() {
        super.init()
        registerLifecycleNotifications()
    }

    deinit {
        captureAngleObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Permissions

    public func checkAndRequestPermissions() async throws {
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        switch videoStatus {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { throw DualFrameError.cameraPermissionDenied }
        case .denied, .restricted:
            throw DualFrameError.cameraPermissionDenied
        @unknown default:
            throw DualFrameError.cameraPermissionDenied
        }

        let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch audioStatus {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            if !granted { throw DualFrameError.microphonePermissionDenied }
        case .denied, .restricted:
            throw DualFrameError.microphonePermissionDenied
        @unknown default:
            throw DualFrameError.microphonePermissionDenied
        }
    }

    // MARK: - Session Configuration & Lifecycle

    public func configureAndStartSession(position: CameraPosition = .rear) async throws {
        try await checkAndRequestPermissions()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                do {
                    if !self.isConfigured {
                        try self.configureSessionLocked(position: position)
                        self.isConfigured = true
                    }
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    public func resumeSessionIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    public func updateDeviceRotationAngle(_ angle: CGFloat) {
        sessionQueue.async { [weak self] in
            self?.currentRotationAngle = angle
        }
    }

    // MARK: - Zoom Control (1x / 2x)

    public func setZoomFactor(_ factor: CGFloat, animated: Bool = true) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentVideoInput?.device else { return }
            let clamped = min(
                max(factor, device.minAvailableVideoZoomFactor),
                min(device.maxAvailableVideoZoomFactor, 6.0)
            )
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if animated {
                    device.ramp(toVideoZoomFactor: clamped, withRate: 8.0)
                } else {
                    device.videoZoomFactor = clamped
                }
                self.currentZoomFactor = clamped
            } catch {
                // Ignore non-fatal zoom lock error
            }
        }
    }

    // MARK: - Camera Switching & Torch

    public func switchCamera(to position: CameraPosition) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                do {
                    try self.reconfigureVideoInputLocked(position: position)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func setVideoTorch(flashState: FlashState, isActiveRecordingOrVideoMode: Bool) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentVideoInput?.device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }

                if !isActiveRecordingOrVideoMode {
                    device.torchMode = .off
                    return
                }
                switch flashState {
                case .off:
                    device.torchMode = .off
                case .on:
                    if device.isTorchModeSupported(.on) {
                        try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                    }
                case .auto:
                    if device.isTorchModeSupported(.auto) {
                        device.torchMode = .auto
                    }
                }
            } catch {
                // Non-fatal torch configuration failure
            }
        }
    }

    // MARK: - Photo & Video Capture Actions

    public func captureHighResolutionPhoto(flashState: FlashState) async throws -> (data: Data, isFrontCamera: Bool) {
        let isFront = currentPosition == .front
        let angle = currentRotationAngle
        // Note: When connection.isVideoMirrored is applied by CaptureService on the photoOutput connection,
        // the returned photo data is already mirrored for the front camera, so we pass isFrontCameraMirrored: false
        // downstream to avoid double-mirroring.
        let data = try await captureService.capturePhoto(
            using: photoOutput,
            flashState: flashState,
            rotationAngle: angle,
            isFrontCamera: isFront
        )
        return (data, false)
    }

    public func startVideoRecording(
        outputURL: URL,
        flashState: FlashState,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        setVideoTorch(flashState: flashState, isActiveRecordingOrVideoMode: true)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard !self.movieOutput.isRecording else { return }
            self.captureService.startMovieRecording(
                using: self.movieOutput,
                outputURL: outputURL,
                rotationAngle: self.currentRotationAngle,
                isFrontCamera: self.currentPosition == .front,
                onFinish: { [weak self] result in
                    self?.setVideoTorch(flashState: .off, isActiveRecordingOrVideoMode: false)
                    onFinish(result)
                }
            )
        }
    }

    public func stopVideoRecording() {
        sessionQueue.async { [weak self] in
            guard let self, self.movieOutput.isRecording else { return }
            self.movieOutput.stopRecording()
        }
    }

    // MARK: - Internal Session Setup

    private func configureSessionLocked(position: CameraPosition) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Use high-resolution 4K preset supported on iPhone 16 so both 16:9 and 9:16 crops remain crisp
        if session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else {
            session.sessionPreset = .high
        }

        // 1. Video Input
        try reconfigureVideoInputLocked(position: position, insideTransaction: true)

        // 2. Audio Input
        if let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
            currentAudioInput = audioInput
        }

        // 3. Photo Output
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            updatePhotoOutputCapabilitiesLocked()
        } else {
            throw DualFrameError.captureSessionConfigurationFailed("Unable to attach AVCapturePhotoOutput.")
        }

        // 4. Movie File Output
        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
            movieOutput.movieFragmentInterval = .invalid
        } else {
            throw DualFrameError.captureSessionConfigurationFailed("Unable to attach AVCaptureMovieFileOutput.")
        }
    }

    private func reconfigureVideoInputLocked(
        position: CameraPosition,
        insideTransaction: Bool = false
    ) throws {
        if !insideTransaction {
            session.beginConfiguration()
        }
        defer {
            if !insideTransaction {
                session.commitConfiguration()
            }
        }

        guard let videoDevice = selectBestCameraDevice(for: position) else {
            throw DualFrameError.cameraDeviceUnavailable
        }

        let newVideoInput = try AVCaptureDeviceInput(device: videoDevice)

        if let existing = currentVideoInput {
            session.removeInput(existing)
        }

        guard session.canAddInput(newVideoInput) else {
            if let existing = currentVideoInput, session.canAddInput(existing) {
                session.addInput(existing)
            }
            throw DualFrameError.captureSessionConfigurationFailed("Cannot add camera input for \(position.rawValue).")
        }

        session.addInput(newVideoInput)
        currentVideoInput = newVideoInput
        currentPosition = position
        currentZoomFactor = 1.0

        // Configure continuous autofocus & auto-exposure for responsive shooting
        do {
            try videoDevice.lockForConfiguration()
            if videoDevice.isFocusModeSupported(.continuousAutoFocus) {
                videoDevice.focusMode = .continuousAutoFocus
            }
            if videoDevice.isExposureModeSupported(.continuousAutoExposure) {
                videoDevice.exposureMode = .continuousAutoExposure
            }
            videoDevice.videoZoomFactor = 1.0
            videoDevice.unlockForConfiguration()
        } catch {
            // Non-fatal focus/exposure configuration error
        }

        if session.outputs.contains(photoOutput) {
            updatePhotoOutputCapabilitiesLocked()
        }

        // Setup iOS 17 / iOS 18 AVCaptureDevice.RotationCoordinator for gravity-level capture orientation
        setupRotationCoordinatorLocked(for: videoDevice)
    }

    private func updatePhotoOutputCapabilitiesLocked() {
        guard let videoDevice = currentVideoInput?.device else { return }
        if let maxDim = videoDevice.activeFormat.supportedMaxPhotoDimensions.last {
            photoOutput.maxPhotoDimensions = maxDim
        }
    }

    private func setupRotationCoordinatorLocked(for device: AVCaptureDevice) {
        captureAngleObservation?.invalidate()
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = coordinator
        currentRotationAngle = coordinator.videoRotationAngleForHorizonLevelCapture

        captureAngleObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.new]
        ) { [weak self] coord, _ in
            let newAngle = coord.videoRotationAngleForHorizonLevelCapture
            self?.updateDeviceRotationAngle(newAngle)
        }
    }

    private func selectBestCameraDevice(for position: CameraPosition) -> AVCaptureDevice? {
        let avPos = position.avPosition
        let deviceTypes: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera,
            .builtInDualCamera,
            .builtInWideAngleCamera
        ]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: avPos
        )
        return discovery.devices.first ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: avPos)
    }

    // MARK: - Interruption & Thermal Notifications

    private func registerLifecycleNotifications() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleSessionWasInterrupted(_:)),
            name: AVCaptureSession.wasInterruptedNotification,
            object: session
        )
        center.addObserver(
            self,
            selector: #selector(handleSessionInterruptionEnded(_:)),
            name: AVCaptureSession.interruptionEndedNotification,
            object: session
        )
        center.addObserver(
            self,
            selector: #selector(handleSessionRuntimeError(_:)),
            name: AVCaptureSession.runtimeErrorNotification,
            object: session
        )
    }

    @objc private func handleSessionWasInterrupted(_ notification: Notification) {
        var message = "Camera session interrupted."
        if let reasonValue = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
           let reason = AVCaptureSession.InterruptionReason(rawValue: reasonValue) {
            switch reason {
            case .videoDeviceNotAvailableInBackground:
                message = "Camera paused in background."
            case .audioDeviceInUseByAnotherClient:
                message = "Microphone is in use by another application."
            case .videoDeviceInUseByAnotherClient:
                message = "Camera is in use by another application."
            case .videoDeviceNotAvailableWithMultipleForegroundApps:
                message = "Camera unavailable in Split View."
            case .videoDeviceNotAvailableDueToSystemPressure:
                message = "Camera paused due to iPhone thermal or system pressure."
            @unknown default:
                break
            }
        }
        onSessionInterruptionChanged?(true, message)
    }

    @objc private func handleSessionInterruptionEnded(_ notification: Notification) {
        onSessionInterruptionChanged?(false, nil)
        resumeSessionIfNeeded()
    }

    @objc private func handleSessionRuntimeError(_ notification: Notification) {
        guard let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError else { return }
        if error.code == .mediaServicesWereReset {
            resumeSessionIfNeeded()
        } else {
            onSessionInterruptionChanged?(true, error.localizedDescription)
        }
    }
}
