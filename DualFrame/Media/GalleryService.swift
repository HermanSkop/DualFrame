import Foundation
import SwiftUI
import Observation

/// Coordinates saving dual captures to local storage and the Photos library (`DualFrame` album),
/// retains local files when PhotoKit saving fails so the user can retry, and provides reactive state for the Gallery UI.
@MainActor
@Observable
public final class GalleryService {
    public private(set) var captureGroups: [CapturedMediaGroup] = []
    public private(set) var isRetryingFailedSaves: Bool = false

    public let storageService: StorageService
    public let mediaLibraryService: MediaLibraryService

    public init(
        storageService: StorageService = StorageService(),
        mediaLibraryService: MediaLibraryService = MediaLibraryService()
    ) {
        self.storageService = storageService
        self.mediaLibraryService = mediaLibraryService
        self.captureGroups = storageService.loadManifest().sorted(by: { $0.capturedAt > $1.capturedAt })
    }

    public var latestCaptureGroup: CapturedMediaGroup? {
        captureGroups.first
    }

    public var pendingRetryCount: Int {
        captureGroups.filter { $0.syncState != .saved }.count
    }

    public func fileURL(for variant: MediaVariant) -> URL {
        storageService.fileURL(forRelativePath: variant.localRelativePath)
    }

    // MARK: - Recording & Saving Dual Photos

    /// Stores both 16:9 and 9:16 processed photos locally, exports them to the `DualFrame` album in Photos,
    /// and retains local files for both Gallery viewing and retry if Photos export fails.
    @discardableResult
    public func storeDualPhoto(
        output: DualPhotoOutput,
        capturedAt: Date = Date()
    ) async throws -> CapturedMediaGroup {
        let token = storageService.makeTimestampToken(for: capturedAt)
        let landscapeFilename = storageService.makeFilename(
            kind: .photo,
            timestampToken: token,
            aspectRatio: .landscape16x9
        )
        let portraitFilename = storageService.makeFilename(
            kind: .photo,
            timestampToken: token,
            aspectRatio: .portrait9x16
        )

        let (landscapeRelPath, landscapeURL) = try storageService.writePhotoData(
            output.landscape.jpegData,
            filename: landscapeFilename
        )
        let (portraitRelPath, portraitURL) = try storageService.writePhotoData(
            output.portrait.jpegData,
            filename: portraitFilename
        )

        var landscapeVariant = MediaVariant(
            aspectRatio: .landscape16x9,
            filename: landscapeFilename,
            localRelativePath: landscapeRelPath,
            pixelWidth: output.landscape.pixelWidth,
            pixelHeight: output.landscape.pixelHeight
        )
        var portraitVariant = MediaVariant(
            aspectRatio: .portrait9x16,
            filename: portraitFilename,
            localRelativePath: portraitRelPath,
            pixelWidth: output.portrait.pixelWidth,
            pixelHeight: output.portrait.pixelHeight
        )

        var syncState: LibrarySyncState = .saved
        var saveErrorMessage: String?

        do {
            let landscapeAssetID = try await mediaLibraryService.saveMediaFileToAlbum(
                fileURL: landscapeURL,
                filename: landscapeFilename,
                kind: .photo,
                creationDate: capturedAt
            )
            landscapeVariant.assetLocalIdentifier = landscapeAssetID

            let portraitAssetID = try await mediaLibraryService.saveMediaFileToAlbum(
                fileURL: portraitURL,
                filename: portraitFilename,
                kind: .photo,
                creationDate: capturedAt
            )
            portraitVariant.assetLocalIdentifier = portraitAssetID
        } catch {
            // Retain local files so the user can still preview in Gallery and retry saving to Photos
            syncState = .pendingRetry
            saveErrorMessage = error.localizedDescription
        }

        let group = CapturedMediaGroup(
            kind: .photo,
            capturedAt: capturedAt,
            timestampToken: token,
            landscape: landscapeVariant,
            portrait: portraitVariant,
            syncState: syncState,
            lastErrorMessage: saveErrorMessage
        )

        insertOrUpdateGroup(group)
        return group
    }

    // MARK: - Recording & Saving Dual Videos

    /// Registers and exports a processed dual video pair (16:9 + 9:16) to the `DualFrame` album in Photos.
    @discardableResult
    public func storeDualVideo(
        output: DualVideoOutput,
        timestampToken: String,
        landscapeFilename: String,
        landscapeRelativePath: String,
        portraitFilename: String,
        portraitRelativePath: String,
        capturedAt: Date = Date()
    ) async -> CapturedMediaGroup {
        var landscapeVariant = MediaVariant(
            aspectRatio: .landscape16x9,
            filename: landscapeFilename,
            localRelativePath: landscapeRelativePath,
            pixelWidth: output.landscape.pixelWidth,
            pixelHeight: output.landscape.pixelHeight,
            durationSeconds: output.landscape.durationSeconds
        )
        var portraitVariant = MediaVariant(
            aspectRatio: .portrait9x16,
            filename: portraitFilename,
            localRelativePath: portraitRelativePath,
            pixelWidth: output.portrait.pixelWidth,
            pixelHeight: output.portrait.pixelHeight,
            durationSeconds: output.portrait.durationSeconds
        )

        var syncState: LibrarySyncState = .saved
        var saveErrorMessage: String?

        do {
            let landscapeAssetID = try await mediaLibraryService.saveMediaFileToAlbum(
                fileURL: output.landscape.fileURL,
                filename: landscapeFilename,
                kind: .video,
                creationDate: capturedAt
            )
            landscapeVariant.assetLocalIdentifier = landscapeAssetID

            let portraitAssetID = try await mediaLibraryService.saveMediaFileToAlbum(
                fileURL: output.portrait.fileURL,
                filename: portraitFilename,
                kind: .video,
                creationDate: capturedAt
            )
            portraitVariant.assetLocalIdentifier = portraitAssetID
        } catch {
            syncState = .pendingRetry
            saveErrorMessage = error.localizedDescription
        }

        let group = CapturedMediaGroup(
            kind: .video,
            capturedAt: capturedAt,
            timestampToken: timestampToken,
            landscape: landscapeVariant,
            portrait: portraitVariant,
            syncState: syncState,
            lastErrorMessage: saveErrorMessage
        )

        insertOrUpdateGroup(group)
        return group
    }

    // MARK: - Retry Failed PhotoKit Exports

    /// Retries saving any capture group whose PhotoKit save previously failed.
    public func retrySaveToPhotos(for groupID: UUID) async throws {
        guard let index = captureGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var group = captureGroups[index]

        isRetryingFailedSaves = true
        defer { isRetryingFailedSaves = false }

        do {
            if group.landscape.assetLocalIdentifier == nil {
                let url = fileURL(for: group.landscape)
                let id = try await mediaLibraryService.saveMediaFileToAlbum(
                    fileURL: url,
                    filename: group.landscape.filename,
                    kind: group.kind,
                    creationDate: group.capturedAt
                )
                group.landscape.assetLocalIdentifier = id
            }

            if group.portrait.assetLocalIdentifier == nil {
                let url = fileURL(for: group.portrait)
                let id = try await mediaLibraryService.saveMediaFileToAlbum(
                    fileURL: url,
                    filename: group.portrait.filename,
                    kind: group.kind,
                    creationDate: group.capturedAt
                )
                group.portrait.assetLocalIdentifier = id
            }

            group.syncState = .saved
            group.lastErrorMessage = nil
            captureGroups[index] = group
            try? storageService.saveManifest(captureGroups)
        } catch {
            group.syncState = .pendingRetry
            group.lastErrorMessage = error.localizedDescription
            captureGroups[index] = group
            try? storageService.saveManifest(captureGroups)
            throw error
        }
    }

    // MARK: - Deletion

    public func deleteCaptureGroup(_ group: CapturedMediaGroup) {
        let landscapeURL = fileURL(for: group.landscape)
        let portraitURL = fileURL(for: group.portrait)
        storageService.removeTemporaryFile(at: landscapeURL)
        storageService.removeTemporaryFile(at: portraitURL)
        captureGroups.removeAll { $0.id == group.id }
        try? storageService.saveManifest(captureGroups)
    }

    // MARK: - Helpers

    private func insertOrUpdateGroup(_ group: CapturedMediaGroup) {
        if let existingIndex = captureGroups.firstIndex(where: { $0.id == group.id }) {
            captureGroups[existingIndex] = group
        } else {
            captureGroups.insert(group, at: 0)
        }
        captureGroups.sort(by: { $0.capturedAt > $1.capturedAt })
        try? storageService.saveManifest(captureGroups)
    }
}
