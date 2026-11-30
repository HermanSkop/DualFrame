import SwiftUI
import AVFoundation
import UIKit

/// Hardware-accelerated full-bleed live camera feed backed by `AVCaptureVideoPreviewLayer`,
/// paired with the superimposed `Portrait` (9:16 cyan frame) and `Landscape` (16:9 white frame + 3x3 grid)
/// crop overlays matching the reference design.
public struct DualFrameLivePreviewStage: View {
    public let session: AVCaptureSession
    public let landscapeConfig: CropConfiguration
    public let portraitConfig: CropConfiguration
    public let showFramingGuides: Bool
    public let shutterFlashActive: Bool

    public init(
        session: AVCaptureSession,
        landscapeConfig: CropConfiguration = .centerLandscape,
        portraitConfig: CropConfiguration = .centerPortrait,
        showFramingGuides: Bool = true,
        shutterFlashActive: Bool = false
    ) {
        self.session = session
        self.landscapeConfig = landscapeConfig
        self.portraitConfig = portraitConfig
        self.showFramingGuides = showFramingGuides
        self.shutterFlashActive = shutterFlashActive
    }

    public var body: some View {
        GeometryReader { proxy in
            let stageSize = proxy.size
            ZStack {
                // 1. Live AVFoundation camera preview layer
                NativeCameraPreviewView(session: session)
                    .frame(width: stageSize.width, height: stageSize.height)
                    .clipped()

                // 2. Superimposed Portrait (9:16) & Landscape (16:9) crop guides
                if showFramingGuides {
                    DualCropFramingOverlay(
                        containerSize: stageSize,
                        landscapeConfig: landscapeConfig,
                        portraitConfig: portraitConfig
                    )
                }

                // 3. White shutter flash effect on photo capture
                if shutterFlashActive {
                    Color.white
                        .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - UIKit AVCaptureVideoPreviewLayer Bridge

private struct NativeCameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewLayerHostView {
        let view = PreviewLayerHostView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        if let connection = view.videoPreviewLayer.connection,
           connection.isVideoRotationAngleSupported(90.0) {
            connection.videoRotationAngle = 90.0
        }
        return view
    }

    func updateUIView(_ uiView: PreviewLayerHostView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }
}

private final class PreviewLayerHostView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // swiftlint:disable:next force_cast
        layer as! AVCaptureVideoPreviewLayer
    }
}

// MARK: - Superimposed Portrait (9:16) + Landscape (16:9) Framing Overlay

/// Draws the two simultaneous crop guides directly over the single live camera feed:
/// - **Portrait (9:16)**: Cyan/mint inset rectangle with thick corner L-brackets and `"Portrait"` label at top-left.
/// - **Landscape (16:9)**: Full-width horizontal band with white boundary lines, thick white corner ticks,
///   internal 3x3 rule-of-thirds grid, and `"Landscape"` label below the top-left tick.
public struct DualCropFramingOverlay: View {
    public let containerSize: CGSize
    public let landscapeConfig: CropConfiguration
    public let portraitConfig: CropConfiguration

    // Reference cyan/mint accent color (#6FF5E0)
    private let portraitCyan = Color(red: 0.44, green: 0.96, blue: 0.88)

    public var body: some View {
        let portraitRect = computePortraitFrameRect(in: containerSize)
        let landscapeRect = computeLandscapeFrameRect(in: containerSize)

        ZStack(alignment: .topLeading) {
            // --- 1. Landscape 16:9 Horizontal Frame & 3x3 Grid ---
            LandscapeFrameOverlayShape(rect: landscapeRect)
                .stroke(Color.white.opacity(0.65), lineWidth: 1.0)

            LandscapeRuleOfThirdsGridShape(rect: landscapeRect)
                .stroke(Color.white.opacity(0.32), lineWidth: 0.75)

            LandscapeCornerTicksShape(rect: landscapeRect, tickLength: 24)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .square))

            Text("Landscape")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.82))
                .position(
                    x: landscapeRect.minX + 42,
                    y: landscapeRect.minY + 18
                )

            // --- 2. Portrait 9:16 Vertical Cyan Frame & Corner L-Brackets ---
            Rectangle()
                .path(in: portraitRect)
                .stroke(portraitCyan.opacity(0.75), lineWidth: 1.2)

            PortraitCornerBracketsShape(rect: portraitRect, bracketLength: 28)
                .stroke(portraitCyan, style: StrokeStyle(lineWidth: 3.5, lineCap: .square, lineJoin: .miter))

            Text("Portrait")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(portraitCyan)
                .position(
                    x: portraitRect.minX + 38,
                    y: portraitRect.minY + 22
                )
        }
        .allowsHitTesting(false)
    }

    /// Computes the inset 9:16 Portrait guide rectangle centered in the camera canvas,
    /// matching the cyan border in the reference screenshot.
    private func computePortraitFrameRect(in size: CGSize) -> CGRect {
        let horizontalInset: CGFloat = 14.0
        let verticalInset: CGFloat = 18.0
        let availableWidth = max(1, size.width - horizontalInset * 2)
        let availableHeight = max(1, size.height - verticalInset * 2)

        let targetRatio: CGFloat = 9.0 / 16.0
        let availableRatio = availableWidth / availableHeight

        let rectWidth: CGFloat
        let rectHeight: CGFloat
        if availableRatio > targetRatio {
            rectHeight = availableHeight
            rectWidth = rectHeight * targetRatio
        } else {
            rectWidth = availableWidth
            rectHeight = rectWidth / targetRatio
        }

        let originX = (size.width - rectWidth) * 0.5
        let originY = (size.height - rectHeight) * 0.5
        return CGRect(x: originX, y: originY, width: rectWidth, height: rectHeight)
    }

    /// Computes the 16:9 Landscape guide rectangle spanning across the full width of the camera canvas,
    /// centered identically to `CropEngine.cropRect(for:configuration:)`.
    private func computeLandscapeFrameRect(in size: CGSize) -> CGRect {
        let width = max(1, size.width)
        let height = width / (16.0 / 9.0)
        let maxSlackY = max(0, size.height - height)
        let normalizedY = (landscapeConfig.normalizedOffset.y + 1.0) * 0.5
        let originY = maxSlackY * normalizedY
        return CGRect(x: 0, y: max(0, originY), width: width, height: height)
    }
}

// MARK: - Vector Overlay Shapes

/// Top and bottom horizontal boundary lines of the 16:9 Landscape frame.
private struct LandscapeFrameOverlayShape: Shape {
    let rect: CGRect

    func path(in bounds: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

/// 3x3 Rule-of-Thirds grid lines inside the 16:9 Landscape frame, with vertical dividers aligned to the Portrait frame.
private struct LandscapeRuleOfThirdsGridShape: Shape {
    let rect: CGRect

    func path(in bounds: CGRect) -> Path {
        var path = Path()
        let thirdW = rect.width / 3.0
        let thirdH = rect.height / 3.0

        // Two internal vertical lines
        for i in 1...2 {
            let x = rect.minX + thirdW * CGFloat(i)
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }

        // Two internal horizontal lines
        for i in 1...2 {
            let y = rect.minY + thirdH * CGFloat(i)
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

/// Thick white horizontal tick marks at the 4 corners of the 16:9 Landscape frame.
private struct LandscapeCornerTicksShape: Shape {
    let rect: CGRect
    let tickLength: CGFloat

    func path(in bounds: CGRect) -> Path {
        var path = Path()
        // Top-left tick
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + tickLength, y: rect.minY))
        // Top-right tick
        path.move(to: CGPoint(x: rect.maxX - tickLength, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Bottom-left tick
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + tickLength, y: rect.maxY))
        // Bottom-right tick
        path.move(to: CGPoint(x: rect.maxX - tickLength, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

/// Thick cyan L-shaped corner brackets at the 4 corners of the 9:16 Portrait frame.
private struct PortraitCornerBracketsShape: Shape {
    let rect: CGRect
    let bracketLength: CGFloat

    func path(in bounds: CGRect) -> Path {
        var path = Path()

        // Top-Left L-bracket
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + bracketLength))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + bracketLength, y: rect.minY))

        // Top-Right L-bracket
        path.move(to: CGPoint(x: rect.maxX - bracketLength, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + bracketLength))

        // Bottom-Left L-bracket
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - bracketLength))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + bracketLength, y: rect.maxY))

        // Bottom-Right L-bracket
        path.move(to: CGPoint(x: rect.maxX - bracketLength, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bracketLength))

        return path
    }
}
