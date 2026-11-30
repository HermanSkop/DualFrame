import Foundation
import SwiftUI
import Observation

/// Top-level application state container managing navigation and shared services.
@MainActor
@Observable
public final class AppState {
    public var isShowingGallery: Bool = false
    public var selectedCaptureGroup: CapturedMediaGroup?

    public let galleryService: GalleryService
    public let cameraViewModel: CameraViewModel

    public init() {
        let storage = StorageService()
        storage.cleanupOrphanedTemporaryRecordings()

        let mediaLib = MediaLibraryService()
        let gallery = GalleryService(storageService: storage, mediaLibraryService: mediaLib)
        let cropEngine = CropEngine()

        self.galleryService = gallery
        self.cameraViewModel = CameraViewModel(
            cameraService: CameraService(),
            imageProcessingService: ImageProcessingService(cropEngine: cropEngine),
            videoProcessingService: VideoProcessingService(cropEngine: cropEngine),
            galleryService: gallery
        )
    }
}
