import Foundation
import AVFoundation

/// Bridges `AVCapturePhotoCaptureDelegate` and `AVCaptureFileOutputRecordingDelegate`
/// to Swift Concurrency (`async/await`) for clean, non-blocking photo and movie capture.
public final class CaptureService: NSObject, Sendable {

    // MARK: - Still Photo Capture

    public func capturePhoto(
        using photoOutput: AVCapturePhotoOutput,
        flashState: FlashState,
        rotationAngle: CGFloat,
        isFrontCamera: Bool
    ) async throws -> Data {
        if let connection = photoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = isFrontCamera
            }
        }

        let settings: AVCapturePhotoSettings
        if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        } else {
            settings = AVCapturePhotoSettings()
        }

        // Per Apple AVCapturePhotoSettings documentation, only assign maxPhotoDimensions
        // when photoOutput.maxPhotoDimensions has valid non-zero dimensions configured.
        let maxDims = photoOutput.maxPhotoDimensions
        if maxDims.width > 0 && maxDims.height > 0 {
            settings.maxPhotoDimensions = maxDims
        }

        if photoOutput.supportedFlashModes.contains(flashState.avFlashMode) {
            settings.flashMode = flashState.avFlashMode
        }

        // Clamp quality prioritization to the maximum level configured on the output
        let maxQuality = photoOutput.maxPhotoQualityPrioritization
        if maxQuality == .quality {
            settings.photoQualityPrioritization = .quality
        } else if maxQuality == .balanced {
            settings.photoQualityPrioritization = .balanced
        } else {
            settings.photoQualityPrioritization = .speed
        }

        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoCaptureDelegate { result in
                continuation.resume(with: result)
            }
            delegate.retainSelf()
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    // MARK: - Movie File Recording

    public func startMovieRecording(
        using movieOutput: AVCaptureMovieFileOutput,
        outputURL: URL,
        rotationAngle: CGFloat,
        isFrontCamera: Bool,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        if let connection = movieOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = isFrontCamera
            }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .standard
            }
        }

        let delegate = MovieRecordingDelegate(onFinish: onFinish)
        delegate.retainSelf()
        movieOutput.startRecording(to: outputURL, recordingDelegate: delegate)
    }
}

// MARK: - Private Delegate Wrappers

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: @Sendable (Result<Data, Error>) -> Void
    private var retainedSelf: PhotoCaptureDelegate?

    init(completion: @escaping @Sendable (Result<Data, Error>) -> Void) {
        self.completion = completion
    }

    func retainSelf() {
        retainedSelf = self
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        defer { retainedSelf = nil }

        if let error {
            completion(.failure(error))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            completion(.failure(DualFrameError.invalidSourceImage))
            return
        }
        completion(.success(data))
    }
}

private final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let onFinish: @Sendable (Result<URL, Error>) -> Void
    private var retainedSelf: MovieRecordingDelegate?

    init(onFinish: @escaping @Sendable (Result<URL, Error>) -> Void) {
        self.onFinish = onFinish
    }

    func retainSelf() {
        retainedSelf = self
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        defer { retainedSelf = nil }

        if let nsError = error as NSError? {
            // Check if AVFoundation successfully finished writing the file despite an interruption
            let successfullyFinished = (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            if successfullyFinished && FileManager.default.fileExists(atPath: outputFileURL.path) {
                onFinish(.success(outputFileURL))
            } else {
                onFinish(.failure(nsError))
            }
            return
        }
        onFinish(.success(outputFileURL))
    }
}
