# Toastscope

An independent thermal camera app for the USB-C InfiRay P2 Pro (`0bda:5830`), with direct USB capture verified on an M4 iPad Pro. This project is not affiliated with or endorsed by the camera manufacturer. Product names identify compatible hardware.

The app provides live thermal imaging, custom palettes, point and area measurements, automatic or manually locked scales, super-sampled previews, photo capture, and raw thermal video recording. Photos and recordings share one gallery. Recordings retain original temperature data for later measurement, recoloring, playback and MP4 rendering, including super sampling. Enhanced stills and exports interpolate the 512×384 reconstruction onto a 1024×768 raster; live reconstruction remains 512×384. The extra display pixels do not add measured detail. See [super-sampling design and validation](docs/SUPER_SAMPLING.md).

## Camera setup

This is currently a development-signed app with an embedded USBDriverKit driver. Open driver settings from Settings → Connection, enable **Toastscope USB Camera**, and reconnect the camera. The camera sends data directly to the iPad over USB; the Mac and Wi-Fi are only used for development and installation.

The app connects through `P2CameraKit` and its public IOKit adapter to our USBDriverKit driver. The driver matches only the camera's USB vendor/product pair. If the driver is unavailable, AVFoundation provides a fallback where supported. Converted video is image-only and cannot supply temperature measurements.

**Direct iPhone USB capture is not supported or verified.** Earlier iPhone investigations did not establish an accessible camera stream. A Mac capture, simulator run or successful build is not evidence of iPhone operation.

## Development

Requirements: Xcode and XcodeGen (`brew bundle`). Apple's Python 3 supports the benchmark utilities. Use the root entry point:

```bash
./run.sh --build-ios          # unsigned app build; does not install
./run.sh --test               # core decoding, processing and file-format tests
./run.sh --test-usb           # command codec, UVC assembly and frame queue tests
./run.sh --test-ui -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
./run.sh --test-metalfx       # optional MetalFX backend checks
./run.sh --test-burst research/evidence/NEW_BENCHMARK
```

`ThermalProbe/project.yml` is canonical. Xcode projects and build products are generated and ignored. Device deployments require the relevant source and a sanitized deployment record to be committed and pushed before installation; signing credentials and device identifiers remain local.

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

For a connected camera on a Mac, `./run.sh --capture` saves one original packed frame to ignored `research/evidence/frame.yuyv`. `./run.sh --capture-burst research/evidence/NEW_BURST` records twelve consecutive frames for benchmark replay. These commands request camera access and save data only when explicitly run. The burst utility checks format and timestamp continuity; its physical burst-capture workflow still needs hardware validation.

Private framework probes, vendor app inspection tools, the old browser relay, hidden hardware-audit commands and duplicate build wrappers have been removed. The app no longer writes an automatic first-frame dump. Original protocol code, public API integrations, useful tests and sanitized historical validation remain. No vendor SDK or proprietary camera software is bundled.

Raw frames, captures, recordings, proprietary downloads, signing material, local logs and research evidence must remain outside commits. The entire local `research/` directory is ignored. Cleanup does not remove existing local research files or user recordings.

## Verified results and remaining hardware tests

- Direct raw capture and temperature decoding were verified on the physical M4 iPad Pro. The native thermal plane is 256×192; the packed USB frame is 256×384 / 196,608 bytes.
- The continuous driver delivered 1,501 frames over 60.050 seconds (25.00 fps) in a measured hardware run, with no reported packet errors, malformed packets, transfer errors, queue drops or delivered sequence gaps in that run. This is an observation, not a sustained-performance guarantee.
- An enhanced preview run measured 23.5 updates/s over 40 seconds on the M4 iPad. USB capture and processed preview rates are measured separately. Super sampling produces a 512×384 display plane; temperature measurements use the original sensor plane.
- Camera command acceptance, readbacks and restoration were tested for the controls documented in [the camera API](docs/CAMERA_API.md). Readback alone does not establish physical calibration accuracy or a compensation parameter's effect.
- Core and simulator checks cover recording fidelity, recovery, reopening, live scrubbing, mixed gallery ordering, super-sampled preview, rendered MP4 export and background finalization. These do not establish sustained real-camera recording performance.

Remaining hardware work includes longer recordings and thermal/load testing, storage exhaustion, reconnect/background recovery across devices and firmware, controlled image-quality comparisons, and temperature comparison against a calibrated reference. The optional Mac burst-capture workflow also needs a physical test.

## Distribution status

Repository cleanup does not make the current development profiles distribution-ready. App Store preparation still includes DriverKit distribution entitlement approval and provisioning, product naming and artwork review, privacy disclosures, compatibility wording, and physical release validation. The current development USB entitlement remains unchanged so existing personal deployments continue to work.

See [the iPad app guide](docs/IPAD_APP.md), [camera API and validated protocol](docs/CAMERA_API.md), [thermal video format](docs/THERMAL_VIDEO_FORMAT.md), and [reconstruction benchmarks](ThermalProbe/Prototype/Burst/README.md). Historical investigation and deployment details remain in Git history and the sanitized deployment records.
