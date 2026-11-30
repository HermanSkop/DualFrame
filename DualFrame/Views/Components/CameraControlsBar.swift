import SwiftUI
import AVFoundation

/// Bottom control deck matching the reference screenshot:
/// - Circular `1x` and `2x` zoom buttons floating inside the lower camera canvas.
/// - Black bottom bar with the circular Gallery thumbnail (left), large red/white Shutter button (center),
///   and circular translucent Camera Switch button (right) overlapping the bottom boundary of the camera feed.
public struct CameraControlsBar: View {
    public let mode: CameraMode
    public let isRecording: Bool
    public let isDisabled: Bool
    public let selectedZoom: CGFloat
    public let latestCapture: CapturedMediaGroup?
    public let galleryService: GalleryService
    public let onSelectZoom: (CGFloat) -> Void
    public let onTriggerShutter: () -> Void
    public let onSwitchCamera: () -> Void
    public let onOpenGallery: () -> Void

    public init(
        mode: CameraMode,
        isRecording: Bool,
        isDisabled: Bool,
        selectedZoom: CGFloat,
        latestCapture: CapturedMediaGroup?,
        galleryService: GalleryService,
        onSelectZoom: @escaping (CGFloat) -> Void,
        onTriggerShutter: @escaping () -> Void,
        onSwitchCamera: @escaping () -> Void,
        onOpenGallery: @escaping () -> Void
    ) {
        self.mode = mode
        self.isRecording = isRecording
        self.isDisabled = isDisabled
        self.selectedZoom = selectedZoom
        self.latestCapture = latestCapture
        self.galleryService = galleryService
        self.onSelectZoom = onSelectZoom
        self.onTriggerShutter = onTriggerShutter
        self.onSwitchCamera = onSwitchCamera
        self.onOpenGallery = onOpenGallery
    }

    public var body: some View {
        VStack(spacing: 18) {
            // Floating 1x / 2x Zoom selector pills inside the bottom of the camera preview
            HStack(spacing: 12) {
                ZoomCircleButton(
                    label: "1x",
                    isSelected: abs(selectedZoom - 1.0) < 0.1
                ) {
                    onSelectZoom(1.0)
                }

                ZoomCircleButton(
                    label: "2x",
                    isSelected: abs(selectedZoom - 2.0) < 0.1
                ) {
                    onSelectZoom(2.0)
                }
            }

            // Main shutter row overlapping the bottom edge of the camera canvas
            HStack {
                // Left: Circular Gallery Thumbnail Button
                Button(action: onOpenGallery) {
                    CircularGalleryThumbnailButton(
                        latestCapture: latestCapture,
                        galleryService: galleryService
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRecording)

                Spacer()

                // Center: Large Shutter / Record Button matching reference ring + red/white core
                Button(action: onTriggerShutter) {
                    ZStack {
                        // Outer white/silver ring
                        Circle()
                            .fill(Color(white: 0.88))
                            .frame(width: 86, height: 86)

                        // Dark inner ring separator
                        Circle()
                            .fill(Color(white: 0.16))
                            .frame(width: 77, height: 77)

                        if mode == .video {
                            RoundedRectangle(
                                cornerRadius: isRecording ? 10 : 35,
                                style: .continuous
                            )
                            .fill(Color(red: 0.98, green: 0.23, blue: 0.18))
                            .frame(
                                width: isRecording ? 34 : 70,
                                height: isRecording ? 34 : 70
                            )
                            .animation(.spring(duration: 0.22), value: isRecording)
                        } else {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 70, height: 70)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.45 : 1.0)
                .accessibilityLabel(
                    mode == .photo
                        ? "Capture Dual Photo"
                        : (isRecording ? "Stop Recording" : "Start Dual Recording")
                )

                Spacer()

                // Right: Circular Dark Translucent Camera Switch Button
                Button(action: onSwitchCamera) {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 60, height: 60)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                            )

                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRecording || isDisabled)
                .opacity((isRecording || isDisabled) ? 0.35 : 1.0)
                .accessibilityLabel("Switch Front or Rear Camera")
            }
            .padding(.horizontal, 36)
        }
    }
}

// MARK: - 1x / 2x Frosted Zoom Button

private struct ZoomCircleButton: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.28)
                            : Color.black.opacity(0.26)
                    )
                    .frame(width: 44, height: 44)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(isSelected ? 0.55 : 0.25),
                                lineWidth: 1
                            )
                    )

                Text(label)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Circular Gallery Thumbnail Badge

private struct CircularGalleryThumbnailButton: View {
    let latestCapture: CapturedMediaGroup?
    let galleryService: GalleryService

    @State private var thumbnailImage: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                Circle()
                    .fill(Color(white: 0.12))
                    .frame(width: 60, height: 60)

                if let thumbnailImage {
                    Image(uiImage: thumbnailImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 60, height: 60)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
            }
            .overlay(
                Circle()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )

            if galleryService.pendingRetryCount > 0 {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 12, height: 12)
                    .offset(x: -2, y: 2)
            }
        }
        .task(id: latestCapture?.id) {
            guard let latestCapture else {
                thumbnailImage = nil
                return
            }
            let url = galleryService.fileURL(for: latestCapture.portrait)
            let kind = latestCapture.kind
            thumbnailImage = await Self.loadPreviewThumbnail(url: url, kind: kind)
        }
        .accessibilityLabel("Open DualFrame Gallery")
    }

    private static func loadPreviewThumbnail(url: URL, kind: MediaKind) async -> UIImage? {
        if kind == .photo {
            return await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)
            }.value
        } else {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            if let (cg, _) = try? await generator.image(at: .zero) {
                return UIImage(cgImage: cg)
            }
            return nil
        }
    }
}
