# P2 Pro on iPhone and iPad: investigation and test tools

Investigation date: October 23, 2026. Target: the user's USB-C InfiRay P2 Pro and stock iOS 27, preferably directly connected.

**The camera works, and a Mac-hosted live relay works. Direct USB-C has now been tested on the iPhone 17 Pro running iOS 27.0.1: the camera is visible in the USB registry, but the app's default USB user-client open is denied, and neither AVFoundation nor ExternalAccessory exposes it.** The inspected official iOS app uses ExternalAccessory, not a bundled generic USB driver. Existing platform evidence strongly disfavors a software-only direct solution on a stock iPhone. This is not a claim of universal impossibility.


**Direct USB-C thermal imaging and temperature readings now work on the tested M4 iPad Pro running iPadOS 27.0.1.** A development-signed USBDriverKit driver reads complete original camera frames without AVFoundation conversion. The user confirmed the temperature readouts are visible. The camera’s absolute temperature accuracy has not been independently calibrated. The earlier AVFoundation-only preview remains available when the raw driver is disabled.

## What was actually verified

| Test | Result | Local evidence |
| --- | --- | --- |
| Physical camera enumeration | VID `0bda`, PID `5830`, USB 2 high speed, firmware descriptor `1101` | `research/evidence/usb-descriptors.txt` |
| All advertised configurations/interfaces | One configuration; UVC VideoControl and VideoStreaming only; no advertised Apple accessory, network, storage, audio, or HID interface | Same descriptor dump |
| Camera frame formats | YUY2, 256×192 and 256×384, both 25 fps | Descriptor dump and `mac-capture.log` |
| Real Mac capture | 75 frames, about 2.83 seconds between first and 75th; 256×384 packed YUYV; 512 bytes per row | `research/evidence/mac-capture.log` and `frame.yuyv` |
| Temperature decoding | Bottom 192 rows: little-endian 16-bit values, Celsius = raw / 64 − 273.15. Initial frame: 20.85–22.35 °C; center 21.725 °C | `research/evidence/frame-statistics.json` |
| Official iOS app acquisition | Downloaded already-owned Thermal P2 from Apple's App Store onto Apple silicon Mac | `/Applications/Thermal P2.app/Wrapper/ThermalP2.app` |
| Vendor app transport | `UISupportedExternalAccessoryProtocols = [com.xinfrared.pios1]`; linked ExternalAccessory; imported EAAccessoryManager and EASession | `research/evidence/vendor-summary.json`, `vendor-frameworks.txt`, `vendor-imports.txt` |
| Actual session-opening implementation | `ALSessionController.openSession` allocates EASession and calls `initWithAccessory:forProtocol:` | `research/evidence/vendor-session-disassembly.txt`, address `0x10000b848` in inspected binary |
| Bundled USB driver / privileges | No Frameworks or driver extension bundle found. Inspected entitlements contain application/team identifiers only, no USB/DriverKit privilege | `research/evidence/vendor-entitlements.plist` (codesign text output) |
| Live relay | Complete 196,608-byte frames with advancing timestamps; missing token rejected with HTTP 403 | `research/evidence/bridge-test.json` |
| Browser rendering | Live image, min/center/max temperatures, selected-point measurement and pause/resume exercised on the Mac | `research/evidence/live-viewer.png` |
| iOS diagnostic build | Unsigned arm64 iPhoneOS build succeeded using installed Xcode 26.2 / SDK 26.2 | `research/evidence/ios-build.log` |
| Decoder tests | 2 tests passed: byte order, lower-half extraction, padded rows, center pixel, truncated input and invalid strides | `research/evidence/swift-tests.log` |

Temperature values are the camera's own estimates, not independently calibrated measurements. Native YUYV was requested and received; conversion to RGB, chroma subsampling, image effects, or compression before temperature extraction can corrupt the data.

The downloaded vendor executable is still FairPlay marked (`cryptid=1`, encrypted range 0x4000–0x5000). The inspected session method lies outside that range. No DRM decryption, re-signing, or modification of the vendor app was needed. Version: 2.0.1 / build 2.0.1.202410221000. Its SHA-256 is recorded in the vendor summary. This is a legitimate installed iOS app bundle, not an exported IPA archive; it supplied the architecture evidence the IPA inspection was intended to obtain.

## Why the vendor app is not a drop-in fix

The working Lightning-model app opens an Apple ExternalAccessory session for `com.xinfrared.pios1`. The connected Android-model camera currently offers UVC endpoints. Adding that protocol string to a replacement app does not make the camera implement the corresponding accessory transport/authentication. Sideloading avoids App Store review, but does not by itself change the operating system's available drivers or kernel-enforced access rights.

Apple's published answers say UVC camera support is implemented on supported USB-C iPads, not iPhones, and that iPhone apps do not have a public raw USB endpoint API. DriverKit's supported mobile platform is M-series iPadOS. These sources establish the documented platform boundary; most specific forum answers predate iOS 27. No claim here substitutes those answers for a fresh iOS 27 hardware test.

- [Apple Media Engineer: iPhone UVC support](https://developer.apple.com/forums/thread/776912)
- [Apple DTS: raw USB access on iPhone, including userspace](https://developer.apple.com/forums/thread/802640)
- [Apple DTS: IOKit on iPhone versus iPadOS, and ExternalAccessory](https://developer.apple.com/forums/thread/793915)
- [USBDriverKit supported platforms](https://developer.apple.com/documentation/usbdriverkit)
- [ExternalAccessory documentation](https://developer.apple.com/documentation/externalaccessory)
- [AccessoryTransportExtension](https://developer.apple.com/documentation/accessorytransportextension): the newer framework routes Wi-Fi sharing / notifications to accessories; it is not a generic USB host API.
- [libusb's own FAQ](https://github.com/libusb/libusb/wiki/FAQ#does-libusb-support-apple-ios-device): does not support iOS.
- [Community P2 Pro protocol implementation](https://github.com/LeoDJ/P2Pro-Viewer): useful reference for the known frame layout; downloaded for inspection only, not bundled into the app.

## Direct-connection device test and remaining unknowns

The phone was subsequently connected, explicitly approved for pairing, and confirmed live as an iPhone 17 Pro running iOS 27.0.1 (24A446), with Developer Mode enabled. The signed app was installed after source/deployment commit `b6c0b38` was pushed to the user-approved private repository `gh123man/thermal-cam`. Wireless development access was verified (`transportType=localNetwork`), and the report was retrieved with the camera attached directly to the phone. A pre-existing OpenP2Pro log dated June 6, 2026 contains zero external cameras, but does not establish the current OS or physical attachment conditions. It is preserved as historical evidence only.

`ThermalProbe` is a new diagnostic app, separate from the existing `/Users/brian/dev/open-p2-pro` project, which was not modified. It records:

1. Hardware model, runtime OS version, and timestamp.
2. Camera authorization, built-in and external AVFoundation discovery.
3. ExternalAccessory devices and protocol strings.
4. A dynamic IOKit diagnostic matching **only** `0bda:5830`, including matching and user-client-open return codes. Build 1 performs no USB transfers. Builds 2–3 additionally inspect this device's children and initialize the private USB host framework, which may read standard descriptors; they send no vendor commands, resets, seize requests, or firmware writes. The normally installed builds request no private entitlements.
5. If a suitable camera becomes accessible, actual raw-frame capture and decoded temperatures.

Observed results (local evidence: `research/evidence/iphone-direct-camera.txt`):

- 14:28:55 UTC: no camera attached; zero matching USB devices.
- 14:29:10 and 14:29:41 UTC: one matching P2 Pro visible for each of the `IOUSBHostDevice` and `IOUSBDevice` class queries (these are views of the same camera, not two cameras).
- Both attached-camera scans: `IOServiceOpen` with user-client type 0 returns `0xe00002e2`, IOKit “not permitted”.
- Camera permission is granted; AVFoundation lists only the front/back built-in cameras, with external-camera count 0.
- ExternalAccessory count is 0.
- The user explicitly confirmed the camera was plugged directly into the iPhone with Thermal Probe open.

This verifies USB enumeration and an actual access denial on the target OS. It establishes failure of the tested standard camera/accessory routes and the default IOKit user-client opening path. It does not prove every undocumented entry point or future exploit impossible. The build uses SDK 26.2; a behavior gated on linking against SDK 27 has not been tested. No raw USB transfers or firmware writes were performed.

The app's lower-level probe is deliberately experimental. Success finding a symbol or opening a user client is not success reading USB endpoints. A rejected default user-client open does not exhaust all undocumented possibilities. No speculative entitlement bypass or jailbreak has been installed.

### Private USB API and entitlement experiments

Development builds 2 and 3 were committed and pushed before wireless installation (`0229aae`, `f4ba8e7`). With the P2 Pro directly attached, fresh scans at 15:40 and 15:46 UTC found:

- `/System/Library/PrivateFrameworks/IOUSBHost.framework/IOUSBHost` **loads successfully on this iPhone**. Lack of public SDK headers does not mean the runtime implementation is absent.
- The camera's `IOUSBHostDevice` and two `IOUSBHostInterface` nodes are visible. Opening each with `IOServiceOpen(type=0)` returns `0xe00002e2` (not permitted).
- The actual private `IOUSBHostDevice` initializer fails at `IOServiceOpen`; both private interface initializers fail in superclass initialization. No usable object or stream is returned.
- The legacy `IOCreatePlugInInterfaceForService` path used by libusb also fails for the device and both interfaces, returning `0xe00002be` (resource shortage) and no plug-in interface. That code alone does not identify its underlying cause.
- Registry children include `AppleUSBHostFrameworkDeviceClient` and `AppleUSBHostFrameworkInterfaceClient`. Device/interface property reads expose only `IOCFPlugInTypes`; reads of the framework-client property dictionaries return empty dictionaries. Thus these reads do not reveal any entitlement requirement.
- `sandbox_check` for `iokit-open` returns zero for the actual Apple USB client classes, IOSurface, and a nonexistent control class. This query cannot identify or rule out the policy responsible for the actual open failure; do not treat it as proof USB access is permitted.

A separate copy of build 3 was signed with the existing development identity, preserving its original entitlements and adding `com.apple.security.exception.iokit-user-client-class` for the four actual Apple USB client classes plus `com.apple.system.diagnostics.iokit-properties`. The local signature verified, including generated DER entitlements. The installation attempt was recorded and pushed first (`a40688f`). **The iPhone rejected it with `MIInstallerErrorDomain`, `0xe8008015`: a valid provisioning profile for this executable was not found.** The variant never ran. Raw reports and install diagnostics are retained locally under ignored `research/evidence/`; the deployment records contain only sanitized results and binary hashes.

These experiments locate two concrete barriers: denied kernel user-client access for the normally provisioned app, and installer enforcement against adding the private entitlement claims ourselves. Apple's [published XNU source](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/IOUserClient.cpp) contains separate service/driver, entitlement, and mandatory access-control checks; more than one can reject an open. Its current public source is not a byte-for-byte identification of the iOS 27 kernel. The exact rejecting check on this phone remains unconfirmed pending a device system log.

There is a [published working USB-camera implementation on jailbroken iOS 14.2](https://danylokos.github.io/0x05/) using libusb/libuvc and explicit USB client exceptions. This establishes an implementation precedent, not compatibility with this iPhone. [TrollStore's supported versions](https://github.com/opa334/TrollStore) stop at specific older releases including 17.0. [Cyanide](https://github.com/kolbicz/Cyanide) explicitly excludes iPhone 17/A19 and iOS 26.1 or later. [usbliter8](https://github.com/JoshAtticus/usbliter8) targets A12/A13. None of those is a verified route for this iPhone 17 Pro on iOS 27.0.1. This does not prove every unpublished exploit impossible.

For kernel-log collection after a test, connect the unlocked phone to the Mac and run `bash research/tools/collect_iphone_usb_logs.sh` in Terminal. Apple's log collector requires a local administrator password. The script requests only recent probe/USB-related messages and saves the archive in ignored local evidence. A wireless legacy MobileDevice syslog attempt did not discover the device, and an LLDB attempt did not reach an expression-ready attached state; neither yielded a kernel denial trace.

## Verified direct iPad test

The P2 Pro was connected directly to the user’s iPad Pro 11-inch (M4), running iPadOS 27.0.1 (24A446). Development installation and report retrieval used Wi-Fi, leaving the iPad’s USB-C port for the camera. Source and deployment record for build 5 were pushed as `f2a5c03` before installation.

- AVFoundation discovers the USB camera with the matching vendor/product IDs. It offers 256×192 and 256×384 at 25 fps, both exposed as `420v`.
- Build 4 deliberately stopped because original packed `yuvs` output was unavailable. Build 5 accepts converted video and displays only the upper 256×192 thermal image.
- At 16:33:49 UTC, build 5 received frame 1; at 16:33:59 UTC, it received frame 250. The upper-image checksum changed between samples. Local evidence: `research/evidence/ipad-build5-camera.txt`.
- The user explicitly confirmed that the image changes with movement after being asked to point at a hand and then a cooler surface.
- The running path uses supported AVFoundation APIs, with low-level USB diagnostics disabled and no private entitlements. Installation and launch both succeeded.

This first test established direct image-only capture. The raw USB driver test below subsequently enabled temperature readings by bypassing the video conversion entirely. Converted video still does not undergo temperature decoding.

To use the installed app, plug the P2 Pro directly into the unlocked iPad and open Thermal Probe. Allow camera access if requested; tap **Scan / Capture** if automatic discovery does not start. The Mac is not in the camera data path. Operation away from the development Wi-Fi and reconnect behavior have not yet been independently tested.

### Raw USB temperatures verified with USBDriverKit

The first working raw driver was deployed as app/driver build 8, from source commit `626ae90`, after pushing its deployment record. The iPad runs a stock OS with Developer Mode enabled; no private entitlement, jailbreak, or camera firmware modification was needed.

- Xcode automatically issued development provisioning profiles containing `com.apple.developer.driverkit` and `com.apple.developer.driverkit.transport.usb` with the development wildcard vendor value. The app profile contains `com.apple.developer.driverkit.communicates-with-drivers`.
- The driver matches only camera VID/PID `0bda:5830` at the **device** level. Matching at the streaming-interface level initially allowed app-to-driver communication but failed to open USB with `0xe00002cd`. Claiming the device, selecting configuration 1 with interface matching disabled, and opening streaming interface 1 resolved that failure after reconnecting the camera.
- It performs standard UVC PROBE/COMMIT for YUY2 format 1, frame 2 (256×384), 25 fps; selects alternate setting 7; and reads isochronous endpoint `0x81`. It sends no vendor-specific commands or firmware writes.
- At 16:56:44 UTC, a successful read returned all **196,608 bytes**, with 800 packets processed, no reported packet errors in that first burst, and one complete frame. Subsequent reads reached sequence 200 by 16:57:22 UTC and continued after restarting the app.
- An independently retrieved raw frame decodes to min **22.7875 °C**, center **30.85 °C**, max **40.0375 °C**. All 49,152 lower-half pixels are plausible temperature words. Raw evidence and hashes stay in ignored `research/evidence/`.
- The user confirmed the temperature values are visible in the app. App build 9 (source `ae25a6e`) moves them above the image so scrolling is unnecessary, retaining driver build 8. The updated app resumed raw capture immediately with experimental USB diagnostics disabled; driver sequence reached 1,491, spanning about five minutes and multiple app launches. User confirmation of a controlled warm/cool comparison and independent absolute calibration remain outstanding.

The initial driver uses bounded synchronous bursts and displays roughly five successful captures per second, rather than continuous 25 fps. Later bursts report some failed USB packets; the assembler invalidates affected frames and publishes only complete, correctly sized frames. Packet-loss rejection, malformed headers, overflow bounds, and recovery are covered by the C++ transport tests. Temperature byte order and row layout are covered by the Swift decoder tests. AddressSanitizer stalled in its runtime initialization on this Mac; transport tests passed with UndefinedBehaviorSanitizer instead.

**Build 10 delivers full-rate raw capture and temperature decoding on the iPad.** Four asynchronous 20 ms USB transfers keep the bus scheduled continuously. A persistent assembler retains partial frames between transfers, and an eight-frame FIFO preserves completed frames for the app. If the app falls behind or is suspended, the oldest buffered frame is dropped and counted. App polling no longer pauses USB capture.

After installation from commit `23b1399` and reconnecting the camera, measured 1,501 delivered frames over 60.050 seconds: **25.00 fps**, with the same USB capture rate. Five-second windows ranged from 24.92 to 25.17 fps because of frame/window boundaries. The first 1,502 captured frames (480,800 USB packets) had zero USB packet errors, malformed packets, transfer errors, queue drops, or delivered sequence gaps. The user confirmed the visibly smoother result. The app displays measured frame rate and skipped frames; the report records capture/delivery rates and transport counters. A no-frame-ready result between polls is expected and is not a lost USB frame. The earlier ~5 fps limitation applies to builds 8–9, not this continuous path.

Transport tests cover complete byte preservation, damaged-packet rejection, bounds, recovery, ordered delivery across 100 frames, and bounded FIFO overflow. Development signing and installation succeeded; no private USB diagnostics are used. Reconnect once after updating the driver so the OS replaces the previous running driver.

To enable raw temperatures, use **Open driver settings** in Thermal Probe, enable **P2 Pro Raw USB** under Drivers, reconnect the camera, and tap **Scan / Capture**. After a driver update, reconnection may be necessary. Disable the driver and reconnect to restore the standard image-only camera path. The Mac and Wi-Fi carry development commands and log retrieval only; the app receives the camera data locally over USB.

An initial packaging error omitted `CFBundlePackageType=DEXT`, so the driver did not appear in Settings despite successful app installation. Build 7 corrected that marker and added a Settings bundle. Earlier project build labels 1–6 had generated bundle metadata `1.0 (1)`; build 7 onward explicitly expands the project version settings into Info.plist. Deployment records and binary hashes distinguish those earlier iterations.

Relevant Apple sources: [development signing without special entitlement approval](https://developer.apple.com/forums/thread/809202), [iPad driver activation and app communication](https://developer.apple.com/documentation/driverkit/creating-drivers-for-ipados), and [DTS on device-level matching when a class driver owns the interface](https://developer.apple.com/forums/thread/789712). This is a personal development installation; distribution requirements are a separate question.

## Usable fallback and its limits

A Mac can already receive the camera and serve its raw thermal frames to a browser. The local relay has been tested in a Mac browser. **Safari on the target iPhone and the LAN connection have not yet been tested.** The implementation uses ordinary HTTP, Canvas and DataView; no browser USB API or native iPhone driver is needed.

```bash
./run.sh --bridge             # Mac-only preview, random access token
./run.sh --bridge --lan       # allow your phone on the same trusted network
```

With `--lan`, open the printed token-bearing URL in iPhone Safari after replacing `<this-Mac-LAN-IP>` with the Mac's LAN address. The camera stays plugged into the Mac. The random token is regenerated on each run; no cloud or third-party service is involved. HTTP is unencrypted, so use a trusted network. Stop with Ctrl-C. Stale/missing camera frames return an error instead of pretending the image is live.

A portable USB-host computer with Wi-Fi could replace the Mac. A wired variant would need separate camera-host and iPhone-facing network-device connections (for example USB Ethernet/NCM); a passive adapter cannot perform that conversion. These portable variants are architecture options, **not built or tested solutions**. A Raspberry Pi Zero's one USB OTG controller is not by itself two independent host/device controllers.

Other routes:

| Route | Assessment |
| --- | --- |
| Same camera, direct iPhone, ordinary sideloaded app | Tested on iOS 27.0.1: USB enumeration succeeds, default user-client open denied, no UVC/EA stream |
| Same camera, tested M4 iPad Pro | Direct raw USB thermal imaging and temperature readings verified through a development-signed USBDriverKit driver |
| Same camera, Mac relay → iPhone browser | Mac capture and browser relay verified; target-phone/LAN test remains |
| Lightning/MFi camera variant + appropriate adapter | Different hardware transport; not a software conversion of this camera |
| Camera firmware rewrite / hidden alternate mode | No verified safe procedure found. Current descriptors do not prove what hardware is physically absent or every possible firmware mode. No firmware written |
| Jailbreak | Not an established route for this target. [Dopamine's published supported versions](https://github.com/opa334/Dopamine) do not include iOS 27. This is not proof that every possible exploit is impossible |

## Camera library

`P2CameraKit` separates the public Swift camera API, IOKit transport, command codec and USBDriverKit backend from the diagnostic UI. See [the camera API and command inventory](docs/CAMERA_API.md) for capabilities, protocol references, validation and current limits. Build 12 hardware tests verified palette and measurement changes with restoration, shutter/image/overexposure property readbacks, identity and temperature queries, and an explicitly approved runtime NUC command while maintaining 25 fps. Unsupported and untested controls are labeled in the inventory.

## Local development

The app first looks for its enabled USBDriverKit driver and decodes complete raw frames when available. Otherwise it falls back to supported AVFoundation discovery: packed YUYV permits decoding, while converted 420v/420f provides an image-only preview. Experimental private USB diagnostics remain disabled unless launched with `--usb-diagnostics`; they are not part of the working capture path. `ThermalProbe/Driver` contains the narrowly matched driver and `ThermalProbe/Shared` contains the fixed app/driver protocol and UVC frame assembler.

Requirements: Xcode, Apple's Python 3, and XcodeGen (`brew bundle`). Descriptor probing additionally uses Homebrew libusb, already installed on this Mac. No third-party Python packages are required for the relay.

```bash
./run.sh --capture            # save a real 256×384 frame
./run.sh --test               # thermal decoder tests
./run.sh --test-usb           # UVC frame assembly and corruption tests
./run.sh --build-ios          # build unsigned; no installation
```

`ThermalProbe/project.yml` is the Xcode source of truth. Generated project/build products are ignored. Raw captures, downloaded sources, extracted proprietary app material and local logs remain under gitignored `research/`; they must not be uploaded with source commits. Auth/session tokens are not persisted in the repository. `research/tools/inspect_vendor.sh` reproduces the metadata inspection using the user's installed app.

## iPad camera interface

The new camera interface adds six display palettes, a draggable temperature spot, hot/cold markers, a lockable temperature scale, freeze/resume, annotated PNG captures and readback-checked camera controls. See [the iPad app guide](docs/IPAD_APP.md). The Enhancements section defaults to multi-frame super-resolution (2× raw thermal preview); MetalFX remains an optional alternative. Explicit saved on/off preferences are retained. Settings show the switches and live processing status without explanatory paragraphs. The earlier post-MetalFX noise-reduction and sharpening filters were removed after hardware feedback showed degraded quality and visible pixel boundaries. The current source adds a separate adaptive thermal-plane denoiser for multi-frame super-resolution, described below. The raw capture driver remains unchanged at build 12.

## Thermal video recording

Photo / Video mode records original thermal temperature planes to a portable `.thermalvideo` file, independently of preview processing. Gallery supports playback, scrubbing, point measurements, palette/scale changes, and MP4 rendering or raw sharing. Super sampling is regenerated from recorded frame history for both playback and rendered video, including clips recorded with enhancement disabled. Recording finishes on backgrounding or disconnection and retains complete frames after an interrupted final write. See [the video workflow](docs/IPAD_APP.md#thermal-video) and [the versioned format](docs/THERMAL_VIDEO_FORMAT.md).

Core and simulator checks cover raw fidelity, timestamps, recovery, recording/reopening, super-sampled preview, MP4 export and background finalization. A decoded 57-frame test MP4 retained every raw frame and matched timestamps within 1/60,000 second. Sustained physical-iPad recording and processing performance remain to be evaluated.

## Experimental burst reconstruction

An experimental [multi-frame thermal super-resolution prototype](ThermalProbe/Prototype/Burst/README.md) provides synthetic quality gates, original-frame burst capture/replay and comparisons with MetalFX. Run its benchmark through `./run.sh --test-burst NEW_OUTPUT_DIRECTORY`. Build 31 exposed the CPU solver through an off-by-default Multi-frame super-resolution switch in Enhancements, and the user reported a substantial real-camera quality improvement. Build 32 accelerates alignment and reconstruction with Metal, retaining the same motion rejection and CPU fallback. All 11 synthetic CPU/GPU comparisons pass; a warmed Mac benchmark measured 256 ms CPU versus 57 ms GPU per burst (4.5×). This is not an iPad frame-rate result. Build 32 subsequently measured 13–14 accepted preview updates/s and 37–43 ms average processing in two short windows on the physical M4 iPad, with Metal active and direct raw USB capture near 25 fps without reported drops/errors. Preview updates are logged separately from USB capture; sustained performance and controlled real-camera quality comparisons remain outstanding.

**Build 34 preview optimization:** removing duplicate image conversion, optimizing exact palette mapping, accelerating alignment sorting and reusing equivalent preprocessing brought the measured M4 iPad preview to **23.5 updates/s over 40 seconds** (five-second windows 22.8–24.7). The observation included 472 reconstructed and 473 existing fallback updates. Color rendering averaged about 0.25 ms; app-receipt-to-publication age was 41–55 ms. The eight-frame history, full alignment search and 60 refinement iterations are unchanged. All 11 synthetic quality cases and 41 optimized core tests pass. This is closer to 25 fps, not a guarantee of uninterrupted 25 fps for every scene or sustained load.

**Build 35 snapshots:** new enhanced captures retain both the original sensor frame and the displayed 512×384 Float32 reconstruction. Gallery offers Raw / Super-sampled viewing, recoloring and export; the selected view persists with edits. Photos and shared PNGs use that view, and rich capture sharing preserves both planes. Older captures remain readable in Raw mode. Temperature measurements always come from the original sensor plane. The reconstruction includes the same conservative fallback regions shown live; no burst is invented for a raw-only capture.

**Build 42 adaptive preview noise reduction:** multi-frame super-resolution now smooths flat thermal areas before palette mapping, including collecting and single-frame fallback views. A bounded noise estimate from the native sensor grid controls an edge-preserving guided filter on the 2× display plane. It adds no sharpening or temporal history. Freeze, recoloring and saved enhanced captures reuse the filtered plane without filtering it again; original sensor measurements and reconstruction eligibility remain unchanged. Synthetic tests cover quantized flat fields, interpolated fallback, edges, thin lines, small hot spots and saved-plane round trips. Live iPad quality and sustained performance still need comparison, especially faint detail and large flat surfaces; the noise cap is preview tuning, not a calibrated camera specification.

Build 42 was installed and launched on the physical M4 iPad after source and signed artifact record `30c4fca` were pushed. It includes the already-deployed build 41 gallery, settings and histogram features. All 51 optimized core tests pass. Device inventory and the startup report confirm build 42; live noise-reduction quality and sustained performance still require evaluation. See [the deployment record](deployments/ipad-adaptive-noise-reduction.json).
