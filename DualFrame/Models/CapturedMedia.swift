import Foundation
import CoreGraphics

/// Media type of a DualFrame capture pair.
public enum MediaKind: String, Codable, Sendable {
    case photo
    case video
}

/// Synchronization state with the system Photos library (`DualFrame` album).
public enum LibrarySyncState: String, Codable, Sendable {
    case saved
    case pendingRetry
    case failed
}

/// Represents a single file output (either 16:9 Landscape or 9:16 Portrait).
public struct MediaVariant: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let aspectRatio: DualAspectRatio
    public let filename: String
    public let localRelativePath: String
    public var assetLocalIdentifier: String?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let durationSeconds: Double?

    public init(
        id: UUID = UUID(),
        aspectRatio: DualAspectRatio,
        filename: String,
        localRelativePath: String,
        assetLocalIdentifier: String? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.aspectRatio = aspectRatio
        self.filename = filename
        self.localRelativePath = localRelativePath
        self.assetLocalIdentifier = assetLocalIdentifier
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
    }
}

/// Represents a paired capture created from a single shutter press (16:9 + 9:16).
public struct CapturedMediaGroup: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let kind: MediaKind
    public let capturedAt: Date
    public let timestampToken: String
    public var landscape: MediaVariant
    public var portrait: MediaVariant
    public var syncState: LibrarySyncState
    public var lastErrorMessage: String?

    public init(
        id: UUID = UUID(),
        kind: MediaKind,
        capturedAt: Date,
        timestampToken: String,
        landscape: MediaVariant,
        portrait: MediaVariant,
        syncState: LibrarySyncState = .saved,
        lastErrorMessage: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.timestampToken = timestampToken
        self.landscape = landscape
        self.portrait = portrait
        self.syncState = syncState
        self.lastErrorMessage = lastErrorMessage
    }

    public func variant(for ratio: DualAspectRatio) -> MediaVariant {
        switch ratio {
        case .landscape16x9:
            return landscape
        case .portrait9x16:
            return portrait
        }
    }
}
