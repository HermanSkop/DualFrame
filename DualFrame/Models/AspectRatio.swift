import Foundation
import CoreGraphics

/// Supported dual output aspect ratios in DualFrame.
public enum DualAspectRatio: String, CaseIterable, Codable, Sendable, Identifiable {
    case landscape16x9 = "LANDSCAPE"
    case portrait9x16 = "PORTRAIT"

    public var id: String { rawValue }

    /// Numeric width-to-height ratio (W / H).
    public var ratio: CGFloat {
        switch self {
        case .landscape16x9:
            return 16.0 / 9.0
        case .portrait9x16:
            return 9.0 / 16.0
        }
    }

    /// Display label for UI badges.
    public var displayName: String {
        switch self {
        case .landscape16x9:
            return "16:9"
        case .portrait9x16:
            return "9:16"
        }
    }

    /// Detailed title for UI headers.
    public var title: String {
        switch self {
        case .landscape16x9:
            return "LANDSCAPE 16:9"
        case .portrait9x16:
            return "PORTRAIT 9:16"
        }
    }

    /// Filename suffix identifier.
    public var filenameSuffix: String {
        rawValue
    }
}

/// Extensible normalized crop configuration.
/// Offset values range from -1.0 to 1.0 where (0, 0) represents an exact center crop.
/// Future versions can bind drag gestures directly to `normalizedOffset` for independent framing.
public struct CropConfiguration: Equatable, Codable, Sendable {
    public var aspectRatio: DualAspectRatio
    public var normalizedOffset: CGPoint

    public init(aspectRatio: DualAspectRatio, normalizedOffset: CGPoint = .zero) {
        self.aspectRatio = aspectRatio
        self.normalizedOffset = CGPoint(
            x: min(max(normalizedOffset.x, -1.0), 1.0),
            y: min(max(normalizedOffset.y, -1.0), 1.0)
        )
    }

    public static let centerLandscape = CropConfiguration(aspectRatio: .landscape16x9, normalizedOffset: .zero)
    public static let centerPortrait = CropConfiguration(aspectRatio: .portrait9x16, normalizedOffset: .zero)
}
