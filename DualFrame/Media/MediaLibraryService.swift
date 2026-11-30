import Foundation
import Photos

/// Thread-safe value container for capturing identifiers out of `@Sendable` PhotoKit change blocks
/// without triggering Swift 6 `Mutation of captured var in concurrently-executing code` errors.
private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            storage = newValue
        }
    }
}

/// Handles PhotoKit authorization, creation/lookup of the `DualFrame` album,
/// and atomic saving of paired 16:9 and 9:16 assets with custom filenames.
public final class MediaLibraryService: Sendable {
    public static let albumName = "DualFrame"

    public init() {}

    // MARK: - Authorization

    public func currentAuthorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Requests read/write PhotoKit access so DualFrame can create/find the `DualFrame` album and save assets.
    public func requestAuthorization() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return newStatus == .authorized || newStatus == .limited
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    // MARK: - Saving Paired Captures

    /// Saves a single photo or video file to the `DualFrame` album in the user's Photos library
    /// preserving the descriptive filename (`IMG_..._LANDSCAPE.jpg`, `VID_..._PORTRAIT.mp4`).
    /// - Returns: The created `PHAsset` localIdentifier.
    public func saveMediaFileToAlbum(
        fileURL: URL,
        filename: String,
        kind: MediaKind,
        creationDate: Date
    ) async throws -> String {
        let authorized = await requestAuthorization()
        guard authorized else {
            throw DualFrameError.photoLibraryPermissionDenied
        }

        let album = try await fetchOrCreateDualFrameAlbum()
        let createdIdentifierBox = LockedBox<String?>(nil)

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = filename
                options.shouldMoveFile = false

                let creationRequest = PHAssetCreationRequest.forAsset()
                creationRequest.creationDate = creationDate

                let resourceType: PHAssetResourceType = (kind == .photo) ? .photo : .video
                creationRequest.addResource(with: resourceType, fileURL: fileURL, options: options)

                if let placeholder = creationRequest.placeholderForCreatedAsset {
                    createdIdentifierBox.value = placeholder.localIdentifier
                    if let albumChangeRequest = PHAssetCollectionChangeRequest(for: album) {
                        let assetsToAdd = NSArray(array: [placeholder])
                        albumChangeRequest.addAssets(assetsToAdd)
                    }
                }
            }
        } catch {
            throw DualFrameError.photoLibrarySaveFailed(error.localizedDescription)
        }

        guard let identifier = createdIdentifierBox.value else {
            throw DualFrameError.photoLibrarySaveFailed("Asset placeholder was not created.")
        }
        return identifier
    }

    // MARK: - Album Management

    private func fetchOrCreateDualFrameAlbum() async throws -> PHAssetCollection {
        if let existing = fetchExistingAlbum() {
            return existing
        }

        let albumIdentifierBox = LockedBox<String?>(nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let createRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
                    withTitle: Self.albumName
                )
                albumIdentifierBox.value = createRequest.placeholderForCreatedAssetCollection.localIdentifier
            }
        } catch {
            throw DualFrameError.photoLibrarySaveFailed("Could not create '\(Self.albumName)' album: \(error.localizedDescription)")
        }

        if let localIdentifier = albumIdentifierBox.value {
            let fetchResult = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [localIdentifier],
                options: nil
            )
            if let created = fetchResult.firstObject {
                return created
            }
        }

        if let fallback = fetchExistingAlbum() {
            return fallback
        }

        throw DualFrameError.photoLibrarySaveFailed("Unable to locate '\(Self.albumName)' album.")
    }

    private func fetchExistingAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Self.albumName)
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: options
        )
        return collections.firstObject
    }
}
