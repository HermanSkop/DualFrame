# macOS Developer Setup & iPhone 16 Deployment Guide (`MAC_SETUP.md`)

This guide walks a macOS developer through cloning the **DualFrame** GitHub repository (or extracting the `.zip` archive), opening the project in Xcode, signing the application, installing it on an **iPhone 16**, and verifying all dual-aspect camera features.

---

## Step 1: Get the Project on macOS (GitHub Clone or ZIP)

### Option A: Clone from GitHub (Recommended)
Open **Terminal** on your Mac and run:

```bash
git clone https://github.com/Mil000D/DualFrame.git
cd DualFrame
```

### Option B: Extract from the ZIP Archive
1. Copy or download `DualFrame.zip` onto your Mac.
2. Double-click the `.zip` file in **Finder** to extract it, or run in **Terminal**:
   ```bash
   unzip DualFrame.zip -d ~/Desktop
   cd ~/Desktop/DualFrame
   ```
3. (Optional) If macOS quarantined the downloaded `.zip` archive, clear the extended quarantine attribute:
   ```bash
   xattr -cr .
   ```

Verify that the folder contains `DualFrame.xcodeproj` and the `DualFrame/` source directory:
```bash
ls -la
```

---

## Step 2: Open the Project in Xcode

Double-click **`DualFrame.xcodeproj`** in Finder, or open it from Terminal:

```bash
open DualFrame.xcodeproj
```

If Xcode prompts **"Trust and Open"** for a downloaded project folder, click **Trust and Open**.

---

## Step 3: Prepare Your iPhone 16 for Development

1. Connect the **iPhone 16** to your Mac using a USB-C data cable.
2. If prompted on the iPhone with **"Trust This Computer?"**, tap **Trust** and enter your device passcode.
3. Enable **Developer Mode** on the iPhone 16 if not already enabled:
   - Open **Settings → Privacy & Security → Developer Mode**.
   - Toggle **Developer Mode** ON and restart the iPhone when prompted.
   - After rebooting, unlock the phone and tap **Turn On** in the Developer Mode alert.

---

## Step 4: Configure Signing in Xcode

1. In Xcode, ensure your Apple ID is added under **Xcode → Settings... → Accounts**.
2. In the left Project Navigator, click the root **`DualFrame`** project icon.
3. Select the **`DualFrame`** target under **TARGETS** and open the **Signing & Capabilities** tab.
4. Ensure **Automatically manage signing** is checked.
5. Select your **Team** from the dropdown menu.
6. Set a unique **Bundle Identifier** if Xcode reports a collision with `com.dualframe.camera` (for example, `com.yourname.dualframe`).

> **Free Apple ID Note:** If you are signing with a free Personal Team rather than a paid Apple Developer Program account, after installing the app on your iPhone 16 open **Settings → General → VPN & Device Management** on the iPhone, select your Developer App certificate, and tap **Trust**.

---

## Step 5: Build and Install on iPhone 16

1. At the top center of the Xcode toolbar, click the run destination dropdown next to the **`DualFrame`** scheme and select your connected **iPhone 16**.
2. Press **`Cmd + R`** (or click the **Run ▶** button).
3. Xcode will compile the Swift source code, sign the app bundle, install **DualFrame** onto your iPhone 16, and launch it automatically.

---

## Step 6: Functional Verification Walkthrough on iPhone 16

Once **DualFrame** launches on the iPhone 16:

1. **Grant Permissions**:
   - Accept **Camera** access.
   - Accept **Microphone** access.
   - When taking your first capture, select **Allow Full Access** for **Photos** so DualFrame can create and save into the `DualFrame` album.
2. **Verify Superimposed Dual Framing Guides**:
   - Confirm the live camera feed shows both the cyan **`Portrait` (`9:16`)** frame with corner L-brackets and the horizontal white **`Landscape` (`16:9`)** frame with corner ticks and rule-of-thirds grid.
   - Test the **`1x`** and **`2x`** zoom buttons above the shutter button.
   - Tap the **Camera Switch** button (bottom right) to test front and rear cameras.
   - Tap the **Flash** bolt (top right) to cycle flash modes, and tap the top-right segmented-bars button (or center timer label) to switch between **VIDEO** and **PHOTO** modes.
3. **Test Dual Photo Capture**:
   - Switch to **PHOTO** mode and press the shutter button once.
   - Confirm both `IMG_YYYYMMDD_HHMMSS_LANDSCAPE.jpg` (`16:9`) and `IMG_YYYYMMDD_HHMMSS_PORTRAIT.jpg` (`9:16`) are saved to the **`DualFrame`** album in the iOS Photos app and appear in the in-app **Gallery**.
4. **Test Dual Video Recording**:
   - Switch to **VIDEO** mode and press the red record button.
   - Record for 5–10 seconds (observing the live `00:00` timer at the top center), then press the stop button.
   - Wait for the non-blocking **`EXPORTING 16:9 + 9:16`** indicator to reach `100%`.
   - Open the in-app **Gallery** (bottom left circular thumbnail) or the iOS **Photos** app (`DualFrame` album) and verify both `VID_YYYYMMDD_HHMMSS_LANDSCAPE.mp4` (`16:9`) and `VID_YYYYMMDD_HHMMSS_PORTRAIT.mp4` (`9:16`) play with synchronized audio and identical duration.
