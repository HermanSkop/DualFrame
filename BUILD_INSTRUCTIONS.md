# Build Instructions — DualFrame (Xcode 16+ / iOS 18+)

This document explains how to open, configure, sign, compile, and test **DualFrame** on macOS using Xcode.

---

## 1. System Requirements

- **macOS**: Sonoma 14.5+ or Sequoia 15.0+
- **Xcode**: Xcode 16.0 or newer (includes the iOS 18 SDK and Swift 6 toolchain)
- **Target Device**: iPhone 16 (or any iPhone running iOS 18.0+)

---

## 2. Opening the Project

1. Extract the `.zip` project archive onto your Mac (for example, by double-clicking it in Finder).
2. If the `.zip` file was downloaded from the internet or email, you can optionally clear macOS quarantine attributes in Terminal inside the extracted folder:
   ```bash
   xattr -cr .
   ```
3. In Finder or Terminal, open `DualFrame.xcodeproj` at the root of the extracted folder:
   ```bash
   open DualFrame.xcodeproj
   ```
4. Xcode will load two targets automatically from the shared scheme:
   - **`DualFrame`** (iOS Application target, deployment target `iOS 18.0`)
   - **`DualFrameTests`** (Unit Test bundle target)

No manual file imports or project reconstruction are required—all Swift files, `Assets.xcassets`, and `DualFrame/SupportingFiles/Info.plist` are linked via relative paths in `DualFrame.xcodeproj/project.pbxproj`.

---

## 3. Configuring Code Signing & Bundle Identifier

1. In the Xcode Project Navigator (left sidebar), click the top-level **`DualFrame`** project icon.
2. Select the **`DualFrame`** target under **TARGETS**.
3. Open the **Signing & Capabilities** tab.
4. Ensure **Automatically manage signing** is checked.
5. Under **Team**, select your Apple Developer Team (or your Personal Team Apple ID).
6. Under **Bundle Identifier**, the default is `com.dualframe.camera`. If provisioning with a Personal Team or shared organization account, append a unique suffix (for example, `com.yourcompany.dualframe.camera`).
7. (Optional) If running unit tests on a physical device, select the **`DualFrameTests`** target and pick the same **Team** under **Signing & Capabilities**.

---

## 4. Verifying Permissions (`Info.plist`)

The project is pre-configured to use `DualFrame/SupportingFiles/Info.plist` (`GENERATE_INFOPLIST_FILE = NO`). Verify that the following privacy keys appear in the **Info** tab of the `DualFrame` target:

- `NSCameraUsageDescription` — Camera capture permission
- `NSMicrophoneUsageDescription` — Audio recording permission for dual videos
- `NSPhotoLibraryUsageDescription` — Read/Write permission to create/find the `DualFrame` album
- `NSPhotoLibraryAddUsageDescription` — Permission to save paired `16:9` and `9:16` media

---

## 5. Building & Running on iPhone 16

> **Note:** While the UI and unit tests compile and run in the iOS Simulator, live `AVCaptureSession` camera capture requires a physical iPhone 16.

1. Connect the **iPhone 16** to your Mac via USB-C (or Wi-Fi debugging).
2. Ensure **Developer Mode** is enabled on the iPhone 16 (**Settings → Privacy & Security → Developer Mode**).
3. In Xcode's top toolbar scheme selector, choose **`DualFrame`** and select your connected **iPhone 16** as the run destination.
4. Press **`Cmd + B`** to build or **`Cmd + R`** to build, install, and launch on the device.
5. On first launch, approve the **Camera**, **Microphone**, and **Photos (Full Access)** prompts so DualFrame can save into the `DualFrame` album.

---

## 6. Running the Unit Test Suite

`DualFrameTests` validates `CropEngine` geometry (`16:9` and `9:16` center cropping, even pixel alignment for hardware encoders, normalized offset clamping, `CIImage` extent resetting) and `MediaProcessingTests` (descriptive filename generation `IMG_YYYYMMDD_HHMMSS_LANDSCAPE.jpg` / `VID_YYYYMMDD_HHMMSS_PORTRAIT.mp4`, dual JPEG synthesis, and manifest persistence).

To run the unit tests in Xcode:
1. Select an iOS 18 Simulator (e.g., **iPhone 16**) or your connected device as the destination.
2. Press **`Cmd + U`** (or choose **Product → Test**).

Or via Terminal on macOS:
```bash
xcodebuild test \
  -project DualFrame.xcodeproj \
  -scheme DualFrame \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

---

## 7. Checklist for First Xcode Verification (Post-Windows Authoring)

Because this project was authored on Windows without running the macOS Xcode compiler, verify the following items upon first opening on macOS:

1. **Clean Build (`Cmd + Shift + K`, then `Cmd + B`)**: Confirm zero warnings/errors under Xcode 16's Swift 6 toolchain.
2. **Physical Camera Sensor Orientation**: Take a test photo and a 5-second test video in portrait hold on iPhone 16; confirm both `IMG_*_LANDSCAPE.jpg` (`16:9`) and `IMG_*_PORTRAIT.jpg` (`9:16`) appear upright in the `DualFrame` Photos album.
3. **Audio/Video Sync**: Play back both `VID_*_LANDSCAPE.mp4` and `VID_*_PORTRAIT.mp4` in the Gallery or Photos app and confirm identical duration and synchronized audio.
