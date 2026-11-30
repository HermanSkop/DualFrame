import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Output of a single cropped photo variant.
public struct ProcessedPhotoOutput: Sendable {
    public let aspectRatio: DualAspectRatio
    public let jpegData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
}

/// Output of dual photo processing from a single camera capture.
public struct DualPhotoOutput: Sendable {
    public let landscape: ProcessedPhotoOutput
    public let portrait: ProcessedPhotoOutput
}

/// High-efficiency Core Image photo processor that generates both 16:9 and 9:16 JPEG outputs
/// from a single captured photo data buffer while preserving EXIF/GPS/TIFF metadata and upright orientation.
/// Marked `@unchecked Sendable` because `CIContext` is thread-safe per Apple documentation.
public final class ImageProcessingService: @unchecked Sendable {
    private let cropEngine: CropEngine
    private let ciContext: CIContext

    public init(cropEngine: CropEngine = CropEngine()) {
        self.cropEngine = cropEngine
        // Use Metal-backed hardware-accelerated CIContext with P3/sRGB color management
        self.ciContext = CIContext(options: [
            .useSoftwareRenderer: false,
            .highQualityDownsample: true,
            .cacheIntermediates: false
        ])
    }

    /// Processes a single source photo buffer into both 16:9 Landscape and 9:16 Portrait high-quality JPEGs.
    /// - Parameters:
    ///   - sourceData: Raw JPEG/HEIC data from `AVCapturePhoto.fileDataRepresentation()`.
    ///   - landscapeConfig: Crop configuration for 16:9 (defaults to center crop).
    ///   - portraitConfig: Crop configuration for 9:16 (defaults to center crop).
    ///   - isFrontCameraMirrored: Whether horizontal mirroring should be applied after upright orientation.
    ///   - compressionQuality: JPEG quality (0.94 preserves fine detail on iPhone 16 24MP/48MP captures).
    public func processDualPhoto(
        from sourceData: Data,
        landscapeConfig: CropConfiguration = .centerLandscape,
        portraitConfig: CropConfiguration = .centerPortrait,
        isFrontCameraMirrored: Bool = false,
        compressionQuality: CGFloat = 0.94
    ) async throws -> DualPhotoOutput {
        let engine = self.cropEngine
        let context = self.ciContext

        return try await Task.detached(priority: .userInitiated) {
            // 1. Decode image with automatic EXIF orientation application
            guard let baseImage = CIImage(
                data: sourceData,
                options: [.applyOrientationProperty: true]
            ) else {
                throw DualFrameError.invalidSourceImage
            }

            let orientedImage: CIImage
            if isFrontCameraMirrored {
                let mirrored = baseImage.oriented(.upMirrored)
                let extent = mirrored.extent
                orientedImage = mirrored.transformed(
                    by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
                )
            } else {
                let extent = baseImage.extent
                if extent.origin != .zero {
                    orientedImage = baseImage.transformed(
                        by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
                    )
                } else {
                    orientedImage = baseImage
                }
            }

            // Extract original metadata dictionary and normalize orientation tag to 1 (Top-Left upright)
            let baseMetadata = Self.extractNormalizedMetadata(from: sourceData)

            // 2. Generate 16:9 Landscape variant
            let landscapeCI = try engine.cropCIImage(
                orientedImage,
                configuration: landscapeConfig,
                ensureEvenDimensions: false
            )
            let landscapeData = try Self.encodeJPEG(
                ciImage: landscapeCI,
                context: context,
                baseMetadata: baseMetadata,
                quality: compressionQuality
            )
            let landscapeOutput = ProcessedPhotoOutput(
                aspectRatio: .landscape16x9,
                jpegData: landscapeData,
                pixelWidth: Int(landscapeCI.extent.width),
                pixelHeight: Int(landscapeCI.extent.height)
            )

            // 3. Generate 9:16 Portrait variant
            let portraitCI = try engine.cropCIImage(
                orientedImage,
                configuration: portraitConfig,
                ensureEvenDimensions: false
            )
            let portraitData = try Self.encodeJPEG(
                ciImage: portraitCI,
                context: context,
                baseMetadata: baseMetadata,
                quality: compressionQuality
            )
            let portraitOutput = ProcessedPhotoOutput(
                aspectRatio: .portrait9x16,
                jpegData: portraitData,
                pixelWidth: Int(portraitCI.extent.width),
                pixelHeight: Int(portraitCI.extent.height)
            )

            return DualPhotoOutput(landscape: landscapeOutput, portrait: portraitOutput)
        }.value
    }

    // MARK: - Metadata & Encoding Helpers

    private static func extractNormalizedMetadata(from data: Data) -> [String: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return [:]
        }

        // Since pixels are already rotated upright into canonical top-left orientation,
        // set EXIF and TIFF Orientation to 1 so viewers do not double-rotate.
        properties[kCGImagePropertyOrientation as String] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        return properties
    }

    private static func encodeJPEG(
        ciImage: CIImage,
        context: CIContext,
        baseMetadata: [String: Any],
        quality: CGFloat
    ) throws -> Data {
        let colorSpace = ciImage.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent, format: .RGBA8, colorSpace: colorSpace) else {
            throw DualFrameError.imageEncodingFailed
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw DualFrameError.imageEncodingFailed
        }

        var metadata = baseMetadata
        metadata[kCGImageDestinationLossyCompressionQuality as String] = quality
        metadata[kCGImagePropertyPixelWidth as String] = cgImage.width
        metadata[kCGImagePropertyPixelHeight as String] = cgImage.height

        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = cgImage.width
            exif[kCGImagePropertyExifPixelYDimension as String] = cgImage.height
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }

        CGImageDestinationAddImage(destination, cgImage, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw DualFrameError.imageEncodingFailed
        }

        return mutableData as Data
    }
}
