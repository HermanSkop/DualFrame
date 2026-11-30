import SwiftUI
import AVKit

/// Detail preview screen allowing the user to inspect both the 16:9 Landscape and 9:16 Portrait outputs
/// from a paired capture, play videos, share either or both files, and retry saving to Photos if needed.
public struct MediaPreviewView: View {
    @Environment(\.dismiss) private var dismiss

    public let group: CapturedMediaGroup
    public var galleryService: GalleryService

    @State private var selectedRatio: DualAspectRatio = .landscape16x9
    @State private var player: AVPlayer?
    @State private var statusAlertMessage: String?

    public init(group: CapturedMediaGroup, galleryService: GalleryService) {
        self.group = group
        self.galleryService = galleryService
    }

    private var activeVariant: MediaVariant {
        group.variant(for: selectedRatio)
    }

    private var activeFileURL: URL {
        galleryService.fileURL(for: activeVariant)
    }

    private var bothFileURLs: [URL] {
        [
            galleryService.fileURL(for: group.landscape),
            galleryService.fileURL(for: group.portrait)
        ]
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 16) {
                    // Aspect ratio switcher (16:9 Landscape vs 9:16 Portrait)
                    HStack(spacing: 10) {
                        ForEach(DualAspectRatio.allCases) { ratio in
                            let isSelected = (ratio == selectedRatio)
                            Button {
                                selectedRatio = ratio
                                reloadVideoPlayerIfNeeded()
                            } label: {
                                Text(ratio.title)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .tracking(1.2)
                                    .foregroundStyle(isSelected ? Color.black : Color.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        isSelected ? Color.white : Color(white: 0.13),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)

                    // Media canvas (Photo viewer or Video player)
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(white: 0.06))

                        if group.kind == .photo {
                            if let data = try? Data(contentsOf: activeFileURL),
                               let image = UIImage(data: data) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .padding(8)
                            } else {
                                Text("IMAGE FILE UNAVAILABLE")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color(white: 0.5))
                            }
                        } else {
                            if let player {
                                VideoPlayer(player: player)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .padding(8)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Metadata & Action footer
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(activeVariant.filename)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)

                                Text("\(activeVariant.pixelWidth) × \(activeVariant.pixelHeight) px")
                                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                                    .foregroundStyle(Color(white: 0.52))
                            }

                            Spacer()

                            if group.syncState != .saved {
                                Button {
                                    Task {
                                        do {
                                            try await galleryService.retrySaveToPhotos(for: group.id)
                                            statusAlertMessage = "Saved both 16:9 and 9:16 files to the DualFrame album."
                                        } catch {
                                            statusAlertMessage = error.localizedDescription
                                        }
                                    }
                                } label: {
                                    Text("RETRY PHOTOS SAVE")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Color.orange, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 12) {
                            ShareLink(item: activeFileURL) {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("SHARE \(selectedRatio.displayName)")
                                }
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 10))
                            }

                            ShareLink(items: bothFileURLs) {
                                HStack(spacing: 6) {
                                    Image(systemName: "rectangle.split.2x1")
                                    Text("SHARE BOTH")
                                }
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("CLOSE") {
                        player?.pause()
                        dismiss()
                    }
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        player?.pause()
                        galleryService.deleteCaptureGroup(group)
                        dismiss()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundStyle(.red)
                    }
                }
            }
            .onAppear {
                reloadVideoPlayerIfNeeded()
            }
            .onDisappear {
                player?.pause()
            }
            .alert(
                "DualFrame",
                isPresented: Binding(
                    get: { statusAlertMessage != nil },
                    set: { if !$0 { statusAlertMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { statusAlertMessage = nil }
            } message: {
                Text(statusAlertMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func reloadVideoPlayerIfNeeded() {
        guard group.kind == .video else { return }
        player?.pause()
        let newPlayer = AVPlayer(url: activeFileURL)
        player = newPlayer
        newPlayer.play()
    }
}
