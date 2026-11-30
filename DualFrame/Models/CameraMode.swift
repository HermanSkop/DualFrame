import Foundation
import AVFoundation

/// Primary capture modes supported by DualFrame.
public enum CameraMode: String, CaseIterable, Identifiable, Sendable {
    case photo = "PHOTO"
    case video = "VIDEO"

    public var id: String { rawValue }
}

/// Physical camera position selection.
public enum CameraPosition: String, Sendable {
    case rear
    case front

    public var avPosition: AVCaptureDevice.Position {
        switch self {
        case .rear:
            return .back
        case .front:
            return .front
        }
    }

    public mutating func toggle() {
        self = (self == .rear) ? .front : .rear
    }
}

/// Flash / torch state for photo and video modes.
public enum FlashState: String, CaseIterable, Sendable {
    case off
    case on
    case auto

    public var avFlashMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .on: return .on
        case .auto: return .auto
        }
    }

    public var systemIconName: String {
        switch self {
        case .off: return "bolt.slash.fill"
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.automatic.fill"
        }
    }

    public var label: String {
        switch self {
        case .off: return "OFF"
        case .on: return "ON"
        case .auto: return "AUTO"
        }
    }

    public mutating func cycle() {
        switch self {
        case .off: self = .on
        case .on: self = .auto
        case .auto: self = .off
        }
    }
}

/// Domain errors across camera, processing, and PhotoKit storage.
public enum DualFrameError: LocalizedError, Sendable, Equatable {
    case cameraPermissionDenied
    case microphonePermissionDenied
    case photoLibraryPermissionDenied
    case cameraDeviceUnavailable
    case captureSessionConfigurationFailed(String)
    case captureInProgress
    case invalidSourceImage
    case cropCalculationFailed
    case imageEncodingFailed
    case videoTrackUnavailable
    case videoProcessingFailed(String)
    case photoLibrarySaveFailed(String)
    case fileSystemError(String)

    public var errorDescription: String? {
        switch self {
        case .cameraPermissionDenied:
            return "Camera access is required to capture dual-frame photos and videos. Enable camera access in Settings."
        case .microphonePermissionDenied:
            return "Microphone access is required to record audio with video. Enable microphone access in Settings."
        case .photoLibraryPermissionDenied:
            return "Photos library access is required to save DualFrame captures."
        case .cameraDeviceUnavailable:
            return "The requested camera device is unavailable on this iPhone."
        case .captureSessionConfigurationFailed(let reason):
            return "Camera configuration failed: \(reason)"
        case .captureInProgress:
            return "A capture or export is already in progress."
        case .invalidSourceImage:
            return "Could not decode the captured source image."
        case .cropCalculationFailed:
            return "Failed to compute valid crop geometry for the capture."
        case .imageEncodingFailed:
            return "Failed to encode the cropped image to JPEG."
        case .videoTrackUnavailable:
            return "No valid video track was found in the recorded movie."
        case .videoProcessingFailed(let reason):
            return "Dual video processing failed: \(reason)"
        case .photoLibrarySaveFailed(let reason):
            return "Could not save to the DualFrame album in Photos: \(reason)"
        case .fileSystemError(let reason):
            return "Storage error: \(reason)"
        }
    }
}
