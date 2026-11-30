import Foundation
import SwiftUI
import Observation
import UIKit

/// Main-actor view model coordinating the single `CameraService`, `ImageProcessingService`,
/// `VideoProcessingService`, and `GalleryService`.
@MainActor
@Observable
public final class CameraViewModel {
    // MARK: - Live UI State

    public var mode: CameraMode = .video
    public var cameraPosition: CameraPosition = .rear
    public var flashState: FlashState = .off
    public var selectedZoomFactor: CGFloat = 1.0
    public var showFramingGuides: Bool = true

    public private(set) var isRecordingVideo: Bool = false
    public private(set) var recordingDurationSeconds: TimeInterval = 0
    public private(set) var isProcessingCapture: Bool = false
    public private(set) var processingStatusText: String?
    public private(set) var processingProgress: Double?

    public private(set) var shutterFlashActive: Bool = false
    public private(set) var isSessionInterrupted: Bool = false
    public private(set) var interruptionMessage: String?
    public var activeError: DualFrameError?

    public var landscapeCropConfig: CropConfiguration = .centerLandscape
    public var portraitCropConfig: CropConfiguration = .centerPortrait

    // MARK: - Dependencies

    public let cameraService: CameraService
    public let imageProcessingService: ImageProcessingService
    public let videoProcessingService: VideoProcessingService
    public let galleryService: GalleryService

    private var recordingTimerTask: Task<Void, Never>?
    private var recordingStartDate: Date?
    private var activeRecordingToken: String?

    public init(
        cameraService: CameraService = CameraService(),
        imageProcessingService: ImageProcessingService = ImageProcessingService(),
        videoProcessingService: VideoProcessingService = VideoProcessingService(),
        galleryService: GalleryService
    ) {
        self.cameraService = cameraService
        self.imageProcessingService = imageProcessingService
        self.videoProcessingService = videoProcessingService
        self.galleryService = galleryService

        bindCameraCallbacks()
        observeDeviceOrientation()
    }

    // MARK: - Lifecycle

    public func onAppear() async {
        updateRotationAngleFromDeviceOrientation()
        do {
            try await cameraService.configureAndStartSession(position: cameraPosition)
        } catch let error as DualFrameError {
            activeError = error
        } catch {
            activeError = .captureSessionConfigurationFailed(error.localizedDescription)
        }
    }

    public func onDisappear() {
        if isRecordingVideo {
            cameraService.stopVideoRecording()
        }
        cameraService.stopSession()
    }

    // MARK: - Controls

    public var isShutterDisabled: Bool {
        isProcessingCapture || isSessionInterrupted
    }

    /// Formatted `MM:SS` recording timer matching the `00:00` top-center display in the reference UI.
    public var formattedRecordingDuration: String {
        let totalSeconds = Int(recordingDurationSeconds)
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public func selectMode(_ newMode: CameraMode) {
        guard !isRecordingVideo, !isProcessingCapture else { return }
        mode = newMode
        if newMode == .photo {
            cameraService.setVideoTorch(flashState: .off, isActiveRecordingOrVideoMode: false)
        }
    }

    public func toggleMode() {
        guard !isRecordingVideo, !isProcessingCapture else { return }
        selectMode(mode == .video ? .photo : .video)
    }

    public func setZoom(_ factor: CGFloat) {
        selectedZoomFactor = factor
        cameraService.setZoomFactor(factor, animated: true)
    }

    public func toggleFlash() {
        flashState.cycle()
        if mode == .video && isRecordingVideo {
            cameraService.setVideoTorch(flashState: flashState, isActiveRecordingOrVideoMode: true)
        }
    }

    public func switchCamera() {
        guard !isRecordingVideo, !isProcessingCapture else { return }
        var next = cameraPosition
        next.toggle()
        Task {
            do {
                try await cameraService.switchCamera(to: next)
                cameraPosition = next
                selectedZoomFactor = 1.0
            } catch let error as DualFrameError {
                activeError = error
            } catch {
                activeError = .captureSessionConfigurationFailed(error.localizedDescription)
            }
        }
    }

    /// Primary shutter / record action triggered by the user pressing the shutter button once.
    public func triggerPrimaryAction() {
        guard !isProcessingCapture else { return }

        switch mode {
        case .photo:
            Task {
                await captureAndProcessDualPhoto()
            }
        case .video:
            if isRecordingVideo {
                stopVideoRecording()
            } else {
                startVideoRecording()
            }
        }
    }

    // MARK: - Dual Photo Capture & Export

    private func captureAndProcessDualPhoto() async {
        guard !isProcessingCapture else { return }
        isProcessingCapture = true
        processingStatusText = "SAVING 16:9 + 9:16"
        processingProgress = nil

        triggerShutterFlashAnimation()

        defer {
            isProcessingCapture = false
            processingStatusText = nil
            processingProgress = nil
        }

        do {
            let captureDate = Date()
            let (rawPhotoData, isFrontCamera) = try await cameraService.captureHighResolutionPhoto(
                flashState: flashState
            )

            let dualOutput = try await imageProcessingService.processDualPhoto(
                from: rawPhotoData,
                landscapeConfig: landscapeCropConfig,
                portraitConfig: portraitCropConfig,
                isFrontCameraMirrored: isFrontCamera
            )

            let savedGroup = try await galleryService.storeDualPhoto(
                output: dualOutput,
                capturedAt: captureDate
            )

            if savedGroup.syncState != .saved, let err = savedGroup.lastErrorMessage {
                activeError = .photoLibrarySaveFailed(err)
            }
        } catch let error as DualFrameError {
            activeError = error
        } catch {
            activeError = .photoLibrarySaveFailed(error.localizedDescription)
        }
    }

    // MARK: - Dual Video Recording & Export

    private func startVideoRecording() {
        guard !isRecordingVideo, !isProcessingCapture else { return }

        let captureDate = Date()
        let token = galleryService.storageService.makeTimestampToken(for: captureDate)
        let rawTempURL = galleryService.storageService.makeTemporaryRawRecordingURL(timestampToken: token)

        activeRecordingToken = token
        recordingStartDate = captureDate
        recordingDurationSeconds = 0
        isRecordingVideo = true
        startRecordingTimer()

        cameraService.startVideoRecording(
            outputURL: rawTempURL,
            flashState: flashState
        ) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.handleFinishedRawRecording(
                    result: result,
                    timestampToken: token,
                    capturedAt: captureDate
                )
            }
        }
    }

    private func stopVideoRecording() {
        guard isRecordingVideo else { return }
        stopRecordingTimer()
        cameraService.stopVideoRecording()
    }

    private func handleFinishedRawRecording(
        result: Result<URL, Error>,
        timestampToken: String,
        capturedAt: Date
    ) async {
        stopRecordingTimer()
        isRecordingVideo = false
        recordingDurationSeconds = 0
        isProcessingCapture = true
        processingStatusText = "EXPORTING 16:9 + 9:16"
        processingProgress = 0.0

        defer {
            isProcessingCapture = false
            processingStatusText = nil
            processingProgress = nil
            activeRecordingToken = nil
        }

        switch result {
        case .failure(let error):
            activeError = .videoProcessingFailed(error.localizedDescription)

        case .success(let rawSourceURL):
            let storage = galleryService.storageService
            let landscapeFilename = storage.makeFilename(
                kind: .video,
                timestampToken: timestampToken,
                aspectRatio: .landscape16x9
            )
            let portraitFilename = storage.makeFilename(
                kind: .video,
                timestampToken: timestampToken,
                aspectRatio: .portrait9x16
            )

            let (landscapeRelPath, landscapeURL) = storage.prepareVideoOutputURL(filename: landscapeFilename)
            let (portraitRelPath, portraitURL) = storage.prepareVideoOutputURL(filename: portraitFilename)

            do {
                let dualVideoOutput = try await videoProcessingService.processDualVideo(
                    sourceURL: rawSourceURL,
                    landscapeDestinationURL: landscapeURL,
                    portraitDestinationURL: portraitURL,
                    landscapeConfig: landscapeCropConfig,
                    portraitConfig: portraitCropConfig,
                    progressHandler: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.processingProgress = fraction
                        }
                    }
                )

                storage.removeTemporaryFile(at: rawSourceURL)

                let savedGroup = await galleryService.storeDualVideo(
                    output: dualVideoOutput,
                    timestampToken: timestampToken,
                    landscapeFilename: landscapeFilename,
                    landscapeRelativePath: landscapeRelPath,
                    portraitFilename: portraitFilename,
                    portraitRelativePath: portraitRelPath,
                    capturedAt: capturedAt
                )

                if savedGroup.syncState != .saved, let err = savedGroup.lastErrorMessage {
                    activeError = .photoLibrarySaveFailed(err)
                }
            } catch let error as DualFrameError {
                activeError = error
            } catch {
                activeError = .videoProcessingFailed(error.localizedDescription)
            }
        }
    }

    // MARK: - Private Helpers

    private func bindCameraCallbacks() {
        cameraService.onSessionInterruptionChanged = { [weak self] interrupted, message in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSessionInterrupted = interrupted
                self.interruptionMessage = message
            }
        }
    }

    private func triggerShutterFlashAnimation() {
        withAnimation(.easeOut(duration: 0.08)) {
            shutterFlashActive = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(110))
            withAnimation(.easeIn(duration: 0.14)) {
                shutterFlashActive = false
            }
        }
    }

    private func startRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, let start = self.recordingStartDate, self.isRecordingVideo else { break }
                self.recordingDurationSeconds = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
    }

    private func observeDeviceOrientation() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateRotationAngleFromDeviceOrientation()
            }
        }
    }

    private func updateRotationAngleFromDeviceOrientation() {
        guard !isRecordingVideo else { return }
        let orientation = UIDevice.current.orientation
        let angle: CGFloat
        switch orientation {
        case .portrait:
            angle = 90.0
        case .landscapeLeft:
            angle = 0.0
        case .landscapeRight:
            angle = 180.0
        case .portraitUpsideDown:
            angle = 270.0
        default:
            return
        }
        cameraService.updateDeviceRotationAngle(angle)
    }
}
