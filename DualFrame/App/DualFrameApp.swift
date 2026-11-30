import SwiftUI

@main
struct DualFrameApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            CameraView(
                viewModel: appState.cameraViewModel,
                galleryService: appState.galleryService,
                isShowingGallery: $appState.isShowingGallery
            )
            .preferredColorScheme(.dark)
            .statusBarHidden(true)
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    appState.cameraViewModel.cameraService.resumeSessionIfNeeded()
                case .background:
                    appState.cameraViewModel.onDisappear()
                case .inactive:
                    break
                @unknown default:
                    break
                }
            }
        }
    }
}
