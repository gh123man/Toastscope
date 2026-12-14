# Toastscope development

## Install on iPad

Toastscope uses an embedded USBDriverKit driver. This project uses development entitlements and lacks the DriverKit distribution approval and provisioning needed for an App Store build. Build and sign both targets locally on a Mac with Xcode, XcodeGen and a development team that can provision the required entitlements.

1. From the repository root, run `brew bundle` and `./run.sh --build-ios`. This generates the Xcode project and checks the unsigned build.
2. Open `ThermalProbe/ThermalProbe.xcodeproj`. In **Signing & Capabilities**, choose your team for both **ThermalProbe** and **P2USBDriver**. Use bundle IDs registered to your team, keeping the driver ID prefixed by the app ID. The app needs permission to communicate with drivers and the extension needs DriverKit and USB transport. Keep signing details local. Regenerating the project resets changes made in Xcode.
3. Connect your iPad, select the **ThermalProbe** scheme and the iPad as the destination, then choose **Product → Run** to sign, install and launch the app.
4. In Toastscope, open **Settings → Connection → Open driver settings**. Enable **Toastscope USB Camera** under **Drivers**, then reconnect the USB-C InfiRay P2 Pro.

The driver matches USB `0bda:5830`. The app uses `P2CameraKit` and its public IOKit adapter. Where supported, AVFoundation can provide a video-only fallback without temperature data. Direct iPhone USB capture is unsupported and unverified.

## README screenshots

```bash
./run.sh --screenshots
./run.sh --screenshots --check
./run.sh --screenshots --skip-build --output /tmp/toastscope-preview
```

Install an iOS Simulator runtime in Xcode and run `brew bundle` for XcodeGen and the WebP encoder. The first command builds the **ToastscopeScreenshots** simulator target and creates a temporary 13-inch iPad Pro simulator. The host renders only its own window, using the app’s SwiftUI camera and gallery views with a [clean thermal PNG](../ThermalProbe/Tools/Screenshots/Thermal-clean.png). It never starts camera capture, embeds the USB driver or reads a personal gallery. The simulator is deleted after rendering.

The camera view displays the original PNG in Spectrum. The PNG contains no temperature measurements or scale limits. For the demo readings, histogram and Iron gallery view, the screenshot host maps each color to its closest Spectrum palette entry and assigns it a simulated temperature between 20 and 275 °C. The PNG and sample code belong only to the screenshot target.

Review both WebP files and commit them with `docs/media/screenshots/screenshots.json` whenever the tracked sources change. GitHub Actions runs the check on pull requests and pushes to main. The manifest records SHA-256 hashes of the sources and images. Simulator rendering can vary slightly between runs, so CI checks the committed images against the manifest without re-rendering them. Use `--check` to verify them with Python alone, `--output` for a separate preview directory and `--skip-build` to reuse a matching local simulator build.

## Build and test

Install Xcode and XcodeGen (`brew bundle`). Apple’s Python 3 supports the benchmark utilities. Run these commands from the repository root.

```bash
./run.sh --build-ios          # unsigned app build only
./run.sh --test               # core decoding, processing and file-format tests
./run.sh --test-usb           # command codec, UVC assembly and frame queue tests
./run.sh --test-ui -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
./run.sh --test-metalfx       # optional MetalFX backend checks
./run.sh --test-burst research/evidence/NEW_BENCHMARK
```

`ThermalProbe/project.yml` is canonical. Xcode projects and build products are generated and ignored. Device deployments require the relevant source and a sanitized deployment record to be committed and pushed before installation. Signing credentials and device identifiers remain local.

| Location | Purpose |
| --- | --- |
| `ThermalProbe/App` | SwiftUI camera, gallery, recording and rendering |
| `ThermalProbe/Sources/P2CameraKit` | Camera API and command serialization |
| `ThermalProbe/Sources/P2DriverTransport` | Public IOKit communication with our driver |
| `ThermalProbe/Driver`, `ThermalProbe/Shared` | USBDriverKit backend, command protocol and UVC assembly |
| `ThermalProbe/Sources/ThermalProbeCore` | Thermal decoding, measurement, palettes and portable file formats |
| `ThermalProbe/Sources/ThermalBurst` | Live and exported super-sampling implementation |
| `ThermalProbe/Prototype/Burst` | Quality benchmarks using the production reconstruction kernels |
| `ThermalProbe/Tools/Capture` | Explicit Mac frame capture for benchmarks |
| `deployments` | Historical, sanitized device deployment records |

For a connected camera on a Mac, `./run.sh --capture` saves one original packed frame to ignored `research/evidence/frame.yuyv`. `./run.sh --capture-burst research/evidence/NEW_BURST` records twelve consecutive frames for benchmark replay. These commands request camera access and save data only when explicitly run. The burst utility checks format and timestamp continuity. Its physical burst-capture workflow still needs hardware validation.

No vendor SDK or proprietary camera software is bundled.

Raw frames, captures, recordings, proprietary downloads, signing material, local logs and research evidence must remain outside commits. The entire local `research/` directory is ignored.

## Verified results and remaining hardware tests

- Direct raw capture and temperature decoding were verified on the physical M4 iPad Pro. The native thermal plane is 256×192. The packed USB frame is 256×384 / 196,608 bytes.
- The continuous driver delivered 1,501 frames over 60.050 seconds (25.00 fps) in a measured hardware run, with no reported packet errors, malformed packets, transfer errors, queue drops or delivered sequence gaps in that run. Sustained performance may vary.
- An enhanced preview run measured 23.5 updates/s over 40 seconds on the M4 iPad. USB capture and processed preview rates are measured separately. Super sampling produces a 512×384 display plane. Temperature measurements use the original sensor plane.
- Camera command acceptance, readbacks and restoration were tested for the controls documented in [the camera API](CAMERA_API.md). Readback alone does not establish physical calibration accuracy or a compensation parameter's effect.
- Core and simulator checks cover recording fidelity, recovery, reopening, live scrubbing, mixed gallery ordering, super-sampled preview, rendered MP4 export and background finalization. These do not establish sustained real-camera recording performance.

Remaining hardware work includes longer recordings and thermal/load testing, storage exhaustion, reconnect/background recovery across devices and firmware, controlled image-quality comparisons, and temperature comparison against a calibrated reference. The optional Mac burst-capture workflow also needs a physical test.

## Distribution status

App Store preparation still includes DriverKit distribution entitlement approval and provisioning, product naming and artwork review, privacy disclosures, compatibility wording, and physical release validation. The current development USB entitlement remains unchanged so existing personal deployments continue to work.

See [the iPad app guide](IPAD_APP.md), [camera API and validated protocol](CAMERA_API.md), [thermal video format](THERMAL_VIDEO_FORMAT.md), and [reconstruction benchmarks](../ThermalProbe/Prototype/Burst/README.md). Historical investigation and deployment details remain in Git history and the sanitized deployment records.
