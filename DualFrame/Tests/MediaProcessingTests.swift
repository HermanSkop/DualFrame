import XCTest
import CoreImage
import CoreGraphics
import UIKit
@testable import DualFrame

final class MediaProcessingTests: XCTestCase {
    private var tempDirectoryURL: URL!
    private var storageService: StorageService!
    private var imageProcessingService: ImageProcessingService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DualFrameTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectoryURL, withIntermediateDirectories: true)
        storageService = StorageService(customRootDirectory: tempDirectoryURL)
        imageProcessingService = ImageProcessingService(cropEngine: CropEngine())
    }

    override func tearDownWithError() throws {
        if let tempDirectoryURL {
            try? FileManager.default.removeItem(at: tempDirectoryURL)
        }
        try super.tearDownWithError()
    }

    func testDescriptiveFilenamesSpecification() {
        let token = "20261130_120000"

        let imgLandscape = storageService.makeFilename(
            kind: .photo,
            timestampToken: token,
            aspectRatio: .landscape16x9
        )
        let imgPortrait = storageService.makeFilename(
            kind: .photo,
            timestampToken: token,
            aspectRatio: .portrait9x16
        )
        let vidLandscape = storageService.makeFilename(
            kind: .video,
            timestampToken: token,
            aspectRatio: .landscape16x9
        )
        let vidPortrait = storageService.makeFilename(
            kind: .video,
            timestampToken: token,
            aspectRatio: .portrait9x16
        )

        XCTAssertEqual(imgLandscape, "IMG_20261130_120000_LANDSCAPE.jpg")
        XCTAssertEqual(imgPortrait, "IMG_20261130_120000_PORTRAIT.jpg")
        XCTAssertEqual(vidLandscape, "VID_20261130_120000_LANDSCAPE.mp4")
        XCTAssertEqual(vidPortrait, "VID_20261130_120000_PORTRAIT.mp4")
    }

    func testDualPhotoProcessingFromSingleCaptureData() async throws {
        // Synthesize a 1600x1200 source JPEG image
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1200))
        let sourceUIImage = renderer.image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 400, y: 300, width: 800, height: 600))
        }
        let sourceData = try XCTUnwrap(sourceUIImage.jpegData(compressionQuality: 0.95))

        let dualOutput = try await imageProcessingService.processDualPhoto(from: sourceData)

        // Verify 16:9 Landscape output dimensions (1600 x 900)
        XCTAssertEqual(dualOutput.landscape.aspectRatio, .landscape16x9)
        XCTAssertEqual(dualOutput.landscape.pixelWidth, 1600)
        XCTAssertEqual(dualOutput.landscape.pixelHeight, 900)
        XCTAssertFalse(dualOutput.landscape.jpegData.isEmpty)

        // Verify 9:16 Portrait output dimensions (675 x 1200)
        XCTAssertEqual(dualOutput.portrait.aspectRatio, .portrait9x16)
        XCTAssertEqual(dualOutput.portrait.pixelWidth, 675)
        XCTAssertEqual(dualOutput.portrait.pixelHeight, 1200)
        XCTAssertFalse(dualOutput.portrait.jpegData.isEmpty)
    }

    func testManifestRoundTripAndFailedSaveRetention() throws {
        let now = Date()
        let token = storageService.makeTimestampToken(for: now)

        let landscape = MediaVariant(
            aspectRatio: .landscape16x9,
            filename: "IMG_\(token)_LANDSCAPE.jpg",
            localRelativePath: "IMG_\(token)_LANDSCAPE.jpg",
            assetLocalIdentifier: nil,
            pixelWidth: 1920,
            pixelHeight: 1080
        )
        let portrait = MediaVariant(
            aspectRatio: .portrait9x16,
            filename: "IMG_\(token)_PORTRAIT.jpg",
            localRelativePath: "IMG_\(token)_PORTRAIT.jpg",
            assetLocalIdentifier: nil,
            pixelWidth: 1080,
            pixelHeight: 1920
        )

        let group = CapturedMediaGroup(
            kind: .photo,
            capturedAt: now,
            timestampToken: token,
            landscape: landscape,
            portrait: portrait,
            syncState: .pendingRetry,
            lastErrorMessage: "Photos permission pending"
        )

        try storageService.saveManifest([group])
        let loaded = storageService.loadManifest()

        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, group.id)
        XCTAssertEqual(loaded.first?.syncState, .pendingRetry)
        XCTAssertEqual(loaded.first?.landscape.filename, "IMG_\(token)_LANDSCAPE.jpg")
        XCTAssertEqual(loaded.first?.portrait.filename, "IMG_\(token)_PORTRAIT.jpg")
    }
}
