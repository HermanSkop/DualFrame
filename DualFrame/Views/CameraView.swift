import SwiftUI

/// Primary screen of DualFrame matching the reference design:
/// - Full-bleed live camera feed with superimposed cyan `Portrait` (9:16) and white `Landscape` (16:9 + 3x3 grid) frames.
/// - Top HUD inside the preview: centered `00:00` timer, top-right circular framing/mode control button, and lightning flash toggle.
/// - Floating `1x` and `2x` zoom buttons above the bottom edge.
/// - Black bottom bar with the circular gallery thumbnail, large red/white shutter button, and circular camera switch button
///   straddling the bottom edge of the camera preview.
public struct CameraView: View {
    @Bindable public var viewModel: CameraViewModel
    public var galleryService: GalleryService
    @Binding public var isShowingGallery: Bool

    public init(
        viewModel: CameraViewModel,
        galleryService: GalleryService,
        isShowingGallery: Binding<Bool>
    ) {
        self.viewModel = viewModel
        self.galleryService = galleryService
        self._isShowingGallery = isShowingGallery
    }

    public var body: some View {
        GeometryReader { screenProxy in
            let bottomDeckHeight: CGFloat = 94

            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()

                // 1. Live camera stage with superimposed Portrait (9:16) and Landscape (16:9) crop guides
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        DualFrameLivePreviewStage(
                            session: viewModel.cameraService.session,
                            landscapeConfig: viewModel.landscapeCropConfig,
                            portraitConfig: viewModel.portraitCropConfig,
                            showFramingGuides: viewModel.showFramingGuides,
                            shutterFlashActive: viewModel.shutterFlashActive
                        )

                        // Top HUD inside the live camera feed
                        topOverlayHUD
                            .padding(.top, 18)
                            .padding(.horizontal, 22)
                    }
                    .frame(
                        width: screenProxy.size.width,
                        height: max(100, screenProxy.size.height - bottomDeckHeight)
                    )

                    // Black bottom bar area below the camera canvas
                    Color.black
                        .frame(width: screenProxy.size.width, height: bottomDeckHeight)
                }

                // 2. Processing status pill when exporting 16:9 + 9:16 files
                if let statusText = viewModel.processingStatusText, viewModel.isProcessingCapture {
                    ProcessingBannerView(
                        statusText: statusText,
                        progress: viewModel.processingProgress
                    )
                    .padding(.bottom, bottomDeckHeight + 82)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                // 3. Zoom pills + Bottom Shutter/Gallery/Switch controls straddling the bottom edge of the preview
                CameraControlsBar(
                    mode: viewModel.mode,
                    isRecording: viewModel.isRecordingVideo,
                    isDisabled: viewModel.isShutterDisabled,
                    selectedZoom: viewModel.selectedZoomFactor,
                    latestCapture: galleryService.latestCaptureGroup,
                    galleryService: galleryService,
                    onSelectZoom: { viewModel.setZoom($0) },
                    onTriggerShutter: { viewModel.triggerPrimaryAction() },
                    onSwitchCamera: { viewModel.switchCamera() },
                    onOpenGallery: { isShowingGallery = true }
                )
                .padding(.bottom, 34)

                // 4. Session interruption overlay
                if viewModel.isSessionInterrupted {
                    interruptionOverlay
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .task {
            await viewModel.onAppear()
        }
        .fullScreenCover(isPresented: $isShowingGallery) {
            GalleryView(galleryService: galleryService)
        }
        .alert(
            "DualFrame Alert",
            isPresented: Binding(
                get: { viewModel.activeError != nil },
                set: { if !$0 { viewModel.activeError = nil } }
            ),
            presenting: viewModel.activeError
        ) { _ in
            Button("OK", role: .cancel) {
                viewModel.activeError = nil
            }
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    // MARK: - Top Overlay HUD (Timer, Mode/Frame Button, Flash Bolt)

    private var topOverlayHUD: some View {
        ZStack {
            // Centered recording timer ("00:00" in video mode, or "PHOTO" indicator in photo mode)
            Button {
                viewModel.toggleMode()
            } label: {
                if viewModel.mode == .video {
                    Text(viewModel.formattedRecordingDuration)
                        .font(.system(size: 18, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
                } else {
                    Text("PHOTO")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isRecordingVideo)

            // Right-aligned circular framing/mode control button + flash lightning bolt
            HStack(spacing: 16) {
                Spacer()

                // Circular dark translucent button with stacked segmented bars icon (toggles Video/Photo mode)
                Button {
                    viewModel.toggleMode()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.42))
                            .frame(width: 56, height: 56)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )

                        DualFrameSegmentedBarsIcon(isPhotoMode: viewModel.mode == .photo)
                            .frame(width: 24, height: 20)
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isRecordingVideo || viewModel.isProcessingCapture)
                .accessibilityLabel("Toggle Photo or Video Mode")

                // Flash toggle lightning bolt icon
                Button {
                    viewModel.toggleFlash()
                } label: {
                    Image(systemName: viewModel.flashState == .off ? "bolt.slash.fill" : "bolt.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(viewModel.flashState == .off ? Color.white.opacity(0.55) : Color.white)
                        .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 1)
                        .frame(width: 34, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Flash")
            }
        }
    }

    // MARK: - Interruption Overlay

    private var interruptionOverlay: some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.white)
                Text(viewModel.interruptionMessage ?? "CAMERA PAUSED")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(white: 0.72))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
    }
}

/// Custom vector icon matching the 3-row segmented horizontal bars inside the top-right circular button
/// in the reference image.
private struct DualFrameSegmentedBarsIcon: View {
    let isPhotoMode: Bool

    var body: some View {
        VStack(spacing: 5) {
            // Top row: full bar
            Rectangle()
                .fill(Color.white)
                .frame(height: 2.5)

            // Middle row: two split segments
            HStack(spacing: 4) {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 8, height: 2.5)
                Rectangle()
                    .fill(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2.5)
            }

            // Bottom row: two split segments (reversed)
            HStack(spacing: 4) {
                Rectangle()
                    .fill(isPhotoMode ? Color(red: 0.44, green: 0.96, blue: 0.88) : Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2.5)
                Rectangle()
                    .fill(isPhotoMode ? Color(red: 0.44, green: 0.96, blue: 0.88) : Color.white)
                    .frame(width: 8, height: 2.5)
            }
        }
    }
}
