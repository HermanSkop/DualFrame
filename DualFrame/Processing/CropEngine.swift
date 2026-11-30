import Foundation
import CoreGraphics
import CoreImage
import AVFoundation

/// Reusable, deterministic crop calculation and frame processing engine.
/// Ensures identical mathematical framing across live SwiftUI previews, still photos, and video frames.
public struct CropEngine: Sendable {

    public init() {}

    // MARK: - Core Crop Geometry

    /// Computes an exact crop rectangle inside `sourceSize` matching the target aspect ratio.
    /// - Parameters:
    ///   - sourceSize: Oriented pixel dimensions of the source buffer/image (width > 0, height > 0).
    ///   - configuration: Aspect ratio (16:9 or 9:16) and normalized offset (-1...1, default .zero for center crop).
    ///   - ensureEvenDimensions: When true, rounds width/height down to even integers (required by H.264/HEVC video encoders).
    /// - Returns: Integral crop rectangle within `0..<sourceSize.width` and `0..<sourceSize.height`.
    public func cropRect(
        for sourceSize: CGSize,
        configuration: CropConfiguration,
        ensureEvenDimensions: Bool = false
    ) throws -> CGRect {
        guard sourceSize.width > 2, sourceSize.height > 2 else {
            throw DualFrameError.cropCalculationFailed
        }

        let targetRatio = configuration.aspectRatio.ratio
        let sourceWidth = sourceSize.width
        let sourceHeight = sourceSize.height
        let sourceRatio = sourceWidth / sourceHeight

        var cropWidth: CGFloat
        var cropHeight: CGFloat

        if sourceRatio > targetRatio {
            // Source is wider than target: constrain by full height, crop horizontally.
            cropHeight = sourceHeight
            cropWidth = sourceHeight * targetRatio
        } else {
            // Source is taller/narrower than target: constrain by full width, crop vertically.
            cropWidth = sourceWidth
            cropHeight = sourceWidth / targetRatio
        }

        if ensureEvenDimensions {
            var evenWidth = Int(floor(cropWidth))
            var evenHeight = Int(floor(cropHeight))
            if evenWidth % 2 != 0 { evenWidth -= 1 }
            if evenHeight % 2 != 0 { evenHeight -= 1 }
            cropWidth = CGFloat(max(2, evenWidth))
            cropHeight = CGFloat(max(2, evenHeight))
        } else {
            cropWidth = floor(cropWidth)
            cropHeight = floor(cropHeight)
        }

        let maxSlackX = max(0, sourceWidth - cropWidth)
        let maxSlackY = max(0, sourceHeight - cropHeight)

        // normalizedOffset.x in [-1, 1] maps to [0, maxSlackX], with 0.0 -> maxSlackX / 2.0
        let normalizedX = (configuration.normalizedOffset.x + 1.0) * 0.5
        let normalizedY = (configuration.normalizedOffset.y + 1.0) * 0.5

        var originX = floor(maxSlackX * normalizedX)
        var originY = floor(maxSlackY * normalizedY)

        if ensureEvenDimensions {
            var ix = Int(originX)
            var iy = Int(originY)
            if ix % 2 != 0 { ix = max(0, ix - 1) }
            if iy % 2 != 0 { iy = max(0, iy - 1) }
            originX = CGFloat(ix)
            originY = CGFloat(iy)
        }

        return CGRect(x: originX, y: originY, width: cropWidth, height: cropHeight)
    }

    /// Computes normalized crop rect (0.0...1.0 in top-left coordinate space) for UI overlays or metadata.
    public func normalizedCropRect(
        for sourceSize: CGSize,
        configuration: CropConfiguration
    ) throws -> CGRect {
        let pixelRect = try cropRect(for: sourceSize, configuration: configuration, ensureEvenDimensions: false)
        return CGRect(
            x: pixelRect.origin.x / sourceSize.width,
            y: pixelRect.origin.y / sourceSize.height,
            width: pixelRect.width / sourceSize.width,
            height: pixelRect.height / sourceSize.height
        )
    }

    // MARK: - Core Image Processing (Photos & Video Frames)

    /// Applies orientation normalization and crops a `CIImage` to the specified configuration,
    /// translating the result so its extent origin sits at `(0, 0)`.
    /// - Note: Core Image uses a bottom-left origin, whereas UI/top-left offset Y points downward.
    public func cropCIImage(
        _ image: CIImage,
        configuration: CropConfiguration,
        ensureEvenDimensions: Bool = false
    ) throws -> CIImage {
        // Normalize origin of input image to (0, 0) if needed
        let baseExtent = image.extent
        let normalizedImage: CIImage
        if baseExtent.origin.x != 0 || baseExtent.origin.y != 0 {
            normalizedImage = image.transformed(
                by: CGAffineTransform(translationX: -baseExtent.origin.x, y: -baseExtent.origin.y)
            )
        } else {
            normalizedImage = image
        }

        let sourceSize = normalizedImage.extent.size
        // Invert Y offset for Core Image bottom-left coordinate space
        let ciConfig = CropConfiguration(
            aspectRatio: configuration.aspectRatio,
            normalizedOffset: CGPoint(
                x: configuration.normalizedOffset.x,
                y: -configuration.normalizedOffset.y
            )
        )
        let rect = try cropRect(
            for: sourceSize,
            configuration: ciConfig,
            ensureEvenDimensions: ensureEvenDimensions
        )

        let cropped = normalizedImage.cropped(to: rect)
        // Translate cropped extent back to (0, 0) for downstream renderers and encoders
        return cropped.transformed(
            by: CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y)
        )
    }

    // MARK: - Video Track Orientation Normalization

    /// Computes an affine transform that normalizes a raw video track with `preferredTransform`
    /// into an upright, positive-quadrant `(0, 0, orientedWidth, orientedHeight)` coordinate space.
    public func uprightVideoGeometry(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> (orientedSize: CGSize, transform: CGAffineTransform) {
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedWidth = abs(transformedRect.width)
        let orientedHeight = abs(transformedRect.height)

        // Shift the transformed bounding box so its minimum corner rests at (0, 0)
        let shiftTransform = preferredTransform.concatenating(
            CGAffineTransform(translationX: -transformedRect.minX, y: -transformedRect.minY)
        )

        return (CGSize(width: orientedWidth, height: orientedHeight), shiftTransform)
    }

    /// Converts a `CGAffineTransform` in top-left video coordinates into a `CIImage` orientation transform.
    public func applyVideoOrientation(
        to image: CIImage,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> CIImage {
        // Determine effective rotation / mirroring from preferredTransform
        let angle = atan2(preferredTransform.b, preferredTransform.a)
        let degrees = Int(round(angle * 180.0 / .pi))
        let determinant = (preferredTransform.a * preferredTransform.d) - (preferredTransform.b * preferredTransform.c)
        let isMirrored = determinant < 0

        var working = image
        switch ((degrees % 360) + 360) % 360 {
        case 90:
            // 90 deg clockwise in top-left space == .right orientation
            working = working.oriented(isMirrored ? .rightMirrored : .right)
        case 180:
            working = working.oriented(isMirrored ? .downMirrored : .down)
        case 270:
            working = working.oriented(isMirrored ? .leftMirrored : .left)
        default:
            if isMirrored {
                working = working.oriented(.upMirrored)
            }
        }

        let extent = working.extent
        if extent.origin != .zero {
            working = working.transformed(
                by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
            )
        }
        return working
    }
}
