import XCTest
import CoreGraphics
import CoreImage
@testable import DualFrame

final class CropEngineTests: XCTestCase {
    private var engine: CropEngine!

    override func setUp() {
        super.setUp()
        engine = CropEngine()
    }

    func testCenterLandscapeCropOn4x3Sensor() throws {
        // iPhone 16 48MP / 12MP 4:3 sensor (4032 x 3024)
        let sourceSize = CGSize(width: 4032, height: 3024)
        let rect = try engine.cropRect(
            for: sourceSize,
            configuration: .centerLandscape,
            ensureEvenDimensions: true
        )

        XCTAssertEqual(rect.width, 4032, accuracy: 0.001)
        // 4032 / (16/9) = 2268
        XCTAssertEqual(rect.height, 2268, accuracy: 0.001)
        XCTAssertEqual(rect.origin.x, 0, accuracy: 0.001)
        // (3024 - 2268) / 2 = 378
        XCTAssertEqual(rect.origin.y, 378, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, 16.0 / 9.0, accuracy: 0.001)
    }

    func testCenterPortraitCropOn4x3Sensor() throws {
        // iPhone 16 4:3 sensor oriented upright in portrait (3024 x 4032)
        let sourceSize = CGSize(width: 3024, height: 4032)
        let rect = try engine.cropRect(
            for: sourceSize,
            configuration: .centerPortrait,
            ensureEvenDimensions: true
        )

        XCTAssertEqual(rect.height, 4032, accuracy: 0.001)
        // 4032 * (9/16) = 2268
        XCTAssertEqual(rect.width, 2268, accuracy: 0.001)
        // (3024 - 2268) / 2 = 378
        XCTAssertEqual(rect.origin.x, 378, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(rect.width / rect.height, 9.0 / 16.0, accuracy: 0.001)
    }

    func testSimultaneous16x9And9x16FromSameCaptureFrame() throws {
        // Verify that a single 3840x2160 4K frame produces valid, non-stretched 16:9 and 9:16 crops
        let sourceSize = CGSize(width: 3840, height: 2160)

        let landscapeRect = try engine.cropRect(
            for: sourceSize,
            configuration: .centerLandscape,
            ensureEvenDimensions: true
        )
        let portraitRect = try engine.cropRect(
            for: sourceSize,
            configuration: .centerPortrait,
            ensureEvenDimensions: true
        )

        // Landscape uses full 3840x2160
        XCTAssertEqual(landscapeRect.width, 3840)
        XCTAssertEqual(landscapeRect.height, 2160)

        // Portrait uses full 2160 height and 1214 (even integer closest to 2160 * 9/16 = 1215) width
        XCTAssertEqual(portraitRect.height, 2160)
        XCTAssertEqual(Int(portraitRect.width) % 2, 0)
        XCTAssertEqual(portraitRect.width, 1214)
        XCTAssertTrue(CGRect(origin: .zero, size: sourceSize).contains(landscapeRect))
        XCTAssertTrue(CGRect(origin: .zero, size: sourceSize).contains(portraitRect))
    }

    func testExtensibleOffsetRepositioningClampsToBounds() throws {
        let sourceSize = CGSize(width: 1920, height: 1080)
        let leftAligned = CropConfiguration(
            aspectRatio: .portrait9x16,
            normalizedOffset: CGPoint(x: -1.0, y: 0.0)
        )
        let rightAligned = CropConfiguration(
            aspectRatio: .portrait9x16,
            normalizedOffset: CGPoint(x: 1.0, y: 0.0)
        )

        let leftRect = try engine.cropRect(for: sourceSize, configuration: leftAligned, ensureEvenDimensions: true)
        let rightRect = try engine.cropRect(for: sourceSize, configuration: rightAligned, ensureEvenDimensions: true)

        XCTAssertEqual(leftRect.origin.x, 0)
        XCTAssertEqual(rightRect.maxX, sourceSize.width, accuracy: 2.0)
    }

    func testCIImageCroppingResetsExtentOriginToZero() throws {
        let baseImage = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1440))
        let croppedLandscape = try engine.cropCIImage(baseImage, configuration: .centerLandscape)
        let croppedPortrait = try engine.cropCIImage(baseImage, configuration: .centerPortrait)

        XCTAssertEqual(croppedLandscape.extent.origin, .zero)
        XCTAssertEqual(croppedLandscape.extent.width, 1920)
        XCTAssertEqual(croppedLandscape.extent.height, 1080)

        XCTAssertEqual(croppedPortrait.extent.origin, .zero)
        XCTAssertEqual(croppedPortrait.extent.width, 810)
        XCTAssertEqual(croppedPortrait.extent.height, 1440)
    }

    func testInvalidSourceDimensionsThrowsError() {
        XCTAssertThrowsError(
            try engine.cropRect(for: CGSize(width: 0, height: 100), configuration: .centerLandscape)
        ) { error in
            XCTAssertEqual(error as? DualFrameError, .cropCalculationFailed)
        }
    }
}
