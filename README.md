# DualFrame — Simultaneous 16:9 & 9:16 Native iOS Camera Application

**DualFrame** is a minimalistic, professional native iOS camera application built in Swift and SwiftUI for **iPhone 16** running **iOS 18+**.

With a single press of the shutter or record button, DualFrame captures one high-resolution source photo or continuous video recording and automatically generates two frame-accurate, un-stretched, zero-black-bar outputs:

1. **Landscape (`16:9`)** — `IMG_YYYYMMDD_HHMMSS_LANDSCAPE.jpg` / `VID_YYYYMMDD_HHMMSS_LANDSCAPE.mp4`
2. **Portrait (`9:16`)** — `IMG_YYYYMMDD_HHMMSS_PORTRAIT.jpg` / `VID_YYYYMMDD_HHMMSS_PORTRAIT.mp4`

Both files are saved automatically into the **`DualFrame`** album in the user's Photos library and indexed in the built-in paired gallery.

---

## 1. Key Features

- **Single-Session Dual Live Preview**: Uses a single `AVCaptureSession` driving two live cropped previews simultaneously (`16:9` Landscape and `9:16` Portrait) at 60 fps using a Metal-backed Core Image pipeline.
- **One-Press Dual Photo Capture**: Captures one full-resolution source frame via `AVCapturePhotoOutput`, normalizes EXIF/device orientation, applies exact `16:9` and `9:16` center crops, preserves EXIF/TIFF metadata, and saves both JPEGs to the `DualFrame` album.
- **One-Press Dual Video Recording**: Records one continuous source movie with audio via `AVCaptureMovieFileOutput`, then runs a single-pass, frame-by-frame streaming transcode (`AVAssetReader` -> Metal `CIContext` + `CropEngine` -> two hardware-accelerated H.264/AAC `AVAssetWriter` instances) so both outputs have:
  - Identical duration
  - Identical presentation timestamps (`CMSampleBufferGetPresentationTimeStamp`)
  - Synchronized audio
  - Consistent frame rate
  - Upright orientation without stretching or black bars
- **Resilient Photos Library Integration**: Creates and reuses the `DualFrame` album via PhotoKit. If PhotoKit permissions are denied or saving fails, local files are retained and marked for one-tap retry in the Gallery.
- **Minimalistic Dark Interface**: Pure black background, white controls, monospace technical typography, rule-of-thirds composition hairlines, live recording timer, and a paired gallery with side-by-side `16:9` and `9:16` inspection, video playback, and `ShareLink` export.

---

## 2. Project Architecture

```text
DualFrame.xcodeproj/
  project.pbxproj
  xcshareddata/xcschemes/DualFrame.xcscheme

DualFrame/
  App/
    DualFrameApp.swift             # Application entry point & scenePhase lifecycle management
    AppState.swift                 # Root dependency container & navigation state

  Camera/
    CameraService.swift            # Single AVCaptureSession engine, interruption/thermal handling, live dual preview output
    CaptureService.swift           # Async/await bridges for AVCapturePhotoCaptureDelegate & AVCaptureFileOutputRecordingDelegate
    CameraPreview.swift            # SwiftUI live preview cards for 16:9 and 9:16 with rule-of-thirds overlay
    CameraViewModel.swift          # MainActor view model coordinating capture, recording timer, and non-blocking export

  Processing/
    CropEngine.swift               # Deterministic crop geometry & CIImage/video orientation engine shared by preview & export
    ImageProcessingService.swift   # Metal-accelerated dual JPEG crop & EXIF metadata normalizer
    VideoProcessingService.swift   # Single-pass AVAssetReader + dual AVAssetWriter frame-by-frame streaming processor

  Media/
    MediaLibraryService.swift      # PhotoKit authorization, DualFrame album management, originalFilename preservation
    StorageService.swift           # Descriptive filename generator, temporary raw recording cleanup, JSON manifest persistence
    GalleryService.swift           # Reactive paired capture store & failed-save retry coordinator

  Models/
    AspectRatio.swift              # DualAspectRatio (16:9 / 9:16) & extensible CropConfiguration (normalizedOffset)
    CameraMode.swift               # CameraMode, CameraPosition, FlashState, and DualFrameError
    CapturedMedia.swift            # MediaVariant and CapturedMediaGroup models

  Views/
    CameraView.swift               # Primary dark camera interface with simultaneous 16:9 and 9:16 previews
    GalleryView.swift              # Paired grid gallery showing both variants per capture
    MediaPreviewView.swift         # Detailed photo viewer, AVPlayer video player, retry button, and ShareLink
    Components/
      CameraControlsBar.swift      # Mode selector, shutter/record trigger, camera switcher, and gallery thumbnail badge
      ProcessingBannerView.swift   # Minimal non-blocking export progress indicator

  Resources/
    Assets.xcassets/               # AppIcon and AccentColor catalogs

  SupportingFiles/
    Info.plist                     # Camera, Microphone, and Photos library usage descriptions & dark UI configuration

  Tests/
    CropEngineTests.swift          # Unit tests for 16:9 & 9:16 crop math, even encoder dimensions, and extensible offsets
    MediaProcessingTests.swift     # Unit tests for descriptive filenames, dual photo processing, and manifest persistence
```

---

## 3. Extensible Crop Engine

`CropEngine` accepts a `CropConfiguration` containing:
- `aspectRatio`: `.landscape16x9` or `.portrait9x16`
- `normalizedOffset`: `CGPoint` in `-1.0 ... 1.0` (defaults to `.zero` for exact center cropping)

Because `CameraService` (live preview), `ImageProcessingService` (still photos), and `VideoProcessingService` (video frames) all call `CropEngine.cropCIImage(_:configuration:ensureEvenDimensions:)`, future versions can bind pan/drag gestures directly to `CameraViewModel.landscapeCropConfig.normalizedOffset` and `portraitCropConfig.normalizedOffset` without modifying the processing pipeline.

---

## 4. Documentation Index

- **[BUILD_INSTRUCTIONS.md](./BUILD_INSTRUCTIONS.md)** — How to open, configure, sign, build, and run unit tests in Xcode.
- **[MAC_SETUP.md](./MAC_SETUP.md)** — Step-by-step handoff guide for extracting the `.zip` archive on macOS, connecting an iPhone 16, and deploying to physical hardware.
