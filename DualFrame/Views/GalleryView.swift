import SwiftUI
import AVFoundation

/// Minimalistic dark gallery screen displaying paired DualFrame captures in a grid.
/// Each item groups its 16:9 Landscape and 9:16 Portrait versions together.
public struct GalleryView: View {
    @Environment(\.dismiss) private var dismiss
    public var galleryService: GalleryService

    @State private var selectedGroup: CapturedMediaGroup?
    @State private var retryErrorMessage: String?

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    public init(galleryService: GalleryService) {
        self.galleryService = galleryService
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if galleryService.captureGroups.isEmpty {
                    emptyGalleryState
                } else {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 14) {
                            ForEach(galleryService.captureGroups) { group in
                                Button {
                                    selectedGroup = group
                                } label: {
                                    DualCaptureGridCell(
                                        group: group,
                                        galleryService: galleryService
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .semibold))
                            Text("CAMERA")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .tracking(1.3)
                        }
                        .foregroundStyle(.white)
                    }
                }

                ToolbarItem(placement: .principal) {
                    Text("DUALFRAME GALLERY")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .tracking(1.6)
                        .foregroundStyle(.white)
                }
            }
            .sheet(item: $selectedGroup) { group in
                MediaPreviewView(
                    group: group,
                    galleryService: galleryService
                )
            }
            .alert(
                "Retry Failed",
                isPresented: Binding(
                    get: { retryErrorMessage != nil },
                    set: { if !$0 { retryErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { retryErrorMessage = nil }
            } message: {
                Text(retryErrorMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyGalleryState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(Color(white: 0.42))

            Text("NO CAPTURES YET")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(Color(white: 0.65))

            Text("Press the shutter once to capture simultaneous 16:9 and 9:16 media.")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.45))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }
}

/// Paired grid card displaying both the 16:9 Landscape and 9:16 Portrait thumbnails for a single capture event.
private struct DualCaptureGridCell: View {
    let group: CapturedMediaGroup
    let galleryService: GalleryService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                // 16:9 thumbnail box
                VariantThumbnailView(
                    variant: group.landscape,
                    kind: group.kind,
                    fileURL: galleryService.fileURL(for: group.landscape)
                )
                .frame(height: 86)

                // 9:16 thumbnail box
                VariantThumbnailView(
                    variant: group.portrait,
                    kind: group.kind,
                    fileURL: galleryService.fileURL(for: group.portrait)
                )
                .frame(width: 54, height: 86)
            }

            HStack {
                Text(group.kind == .photo ? "PHOTO PAIR" : "VIDEO PAIR")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(.white)

                Spacer()

                if group.syncState != .saved {
                    Text("RETRY")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                } else {
                    Text("16:9 + 9:16")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.52))
                }
            }

            Text(group.timestampToken)
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(white: 0.44))
        }
        .padding(10)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}

/// Renders a local photo or video first-frame thumbnail inside the Gallery grid.
private struct VariantThumbnailView: View {
    let variant: MediaVariant
    let kind: MediaKind
    let fileURL: URL

    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(white: 0.13))

            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Image(systemName: kind == .photo ? "photo" : "film")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color(white: 0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text(variant.aspectRatio.displayName)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                .padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .task(id: fileURL) {
            thumbnail = await Self.generateThumbnail(for: fileURL, kind: kind)
        }
    }

    private static func generateThumbnail(for url: URL, kind: MediaKind) async -> UIImage? {
        if kind == .photo {
            return await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)
            }.value
        } else {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            if let (cgImage, _) = try? await generator.image(at: .zero) {
                return UIImage(cgImage: cgImage)
            }
            return nil
        }
    }
}
