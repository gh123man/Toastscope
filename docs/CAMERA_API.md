# P2CameraKit

Reusable Swift library and USBDriverKit backend for the USB-C InfiRay P2 Pro (`0bda:5830`) on M-series iPadOS. This is a development-signed personal installation. Hardware capability varies by firmware; a compiled method is not evidence that a camera accepts it.

## Structure and use

- `Sources/P2CameraKit`: public Swift API, async command serialization, capture streams, frame/measurement types.
- `Sources/P2DriverTransport`: public-IOKit adapter with version/length checks.
- `Shared/P2CommandPlan.hpp`: bounded, allowlisted command packet codec shared with native tests.
- `Driver`: continuous asynchronous USB capture plus a polled command transaction state machine. Each call performs at most one control transfer; busy waits yield so USB completions keep running.
- `ThermalProbe` is the iPad camera UI. Other apps can use the same library without its UI. The unused private USB probes and historical hardware-audit runners have been removed; the sanitized validation results below remain as protocol provenance.

```swift
import P2CameraKit
let camera = P2Camera()
try camera.connect()
for try await frame in camera.frames() {
    let thermal = try frame.temperatures()
    // frame.raw contains the original 196,608 bytes; no video conversion.
    // Use thermal.celsius, minimum, maximum, center, or frame statistics.
}
// Commands can run concurrently with frame consumption:
let gain = try await camera.gain()
try await camera.setPalette(.ironRed)
camera.disconnect()
```

`connect()` opens the driver and initializes capture; `probeCapabilities()` can then query the command interface. One frame consumer per camera. Stream delivery buffers the newest three frames; consumers can detect gaps using the driver sequence. The driver separately buffers eight frames and counts overflows. Cancel the stream to stop delivery and close the connection with `disconnect()`. The current driver keeps USB capture running while the camera remains attached; disconnecting an app client is not a camera power-off command. Reconnect cancels stale queued library commands through a session generation check. A command already enqueued to the serialized command queue completes or times out; cancellation detected before enqueue is honored.

## Implemented command inventory

The following list describes the implemented protocol surface. Hardware evidence from build 12 is summarized below and recorded in [the validation manifest](camera-command-validation.json). Getters and setters are separate operations even when grouped below. All setters validate ranges in the driver, before USB I/O. No generic vendor-command or memory-write escape is exposed.

| API / function | Wire command | Parameters |
| --- | --- | --- |
| `deviceInformation` | `8405` | Chip ID, firmware date, qualification, IR sensor info, project info, firmware version, part number, serial number, sensor ID |
| `palette` / `setPalette` | `8409` / `C409` | Paths 0/1; white-hot, iron-red, rainbow 1–5, red-hot, hot-red, black-hot; reserved palette 2 rejected |
| `measurement` / `setMeasurement` | `8514` / `C514` | Distance, reflected temperature, atmospheric temperature, emissivity, transmittance, gain |
| Unit-aware measurement convenience methods | Same | Emissivity, transmittance, Celsius ambient/reflected temperature, high/low gain, distance with explicit encoding |
| `autoShutter` / `setAutoShutter` | `8214` / `C214` | Enabled; minimum/maximum interval; temperature threshold; protection enable; manual minimum interval; high/low gain protection thresholds; two startup delays; two gain-change delays |
| `image` / `setImage` | `8314` / `C314` | Temporal/spatial noise reduction; detail enhancement; brightness; contrast; AGC mode, maximum gain, brightness offset, enable; mirror/flip |
| `overexposure` / `setOverexposure` | `8414` / `C414` | Protection enable; pixel threshold; pixel-count threshold; close delay |
| `shutterState` | `830C` | Raw control and position flags; position polarity not independently verified |
| `setShutterControl` | `410C` | Enable/disable shutter control |
| `setShutter` | `420C` | Open/close shutter |
| `calibrateShutter` | `C10D`, parameter 0 | Runtime B/NUC update; no factory OOC write |
| `shutterReference` | `840C` P2 default, `890C` SDK variant (rejected by tested firmware) | Raw reference value; no unverified Celsius conversion |
| `sensorReference` | `8B0D` | Raw sensor reference value |
| `firmwareMaximum`, `firmwareMinimum` | `8111`, `8211` | Raw firmware temperature words |
| `firmwareExtrema` | `8311` | Raw extrema/coordinate block |
| `firmwareTemperature` | `8611` | One pixel, raw firmware word |
| `firmwareLine`, `firmwareRectangle` | `8911`, `8C11` | Raw firmware statistics block |
| `zoom` | `0112`–`0412` | In/out; 1–4 steps; centered or a specified pixel; path 0/1 |

Frame analysis is independent of firmware measurement commands: original YUYV preview bytes, original radiometric data, Kelvin/64 to Celsius decoding, min/max/center, pixel temperature, and line/rectangle min/max/mean and locations. Library coordinates are zero-based; firmware command coordinates are converted to one-based and bounded to 256×192.

## Hardware validation and supported commands

Build 12 (`486e758`) was tested directly on the user's P2 Pro attached to an M4 iPad Pro running iPadOS 27.0.1. The automatic audit ran only when explicitly launched. The final app build 13 retains driver build 12 and was also verified in normal mode at 24.993–25.019 fps with zero recorded errors or dropped frames over the first 378 frames. Raw capture continued at approximately 25 fps with zero USB packet errors, malformed packets, transfer errors, queue drops or delivered sequence gaps during the recorded test. A short startup burst after an app restart can make one measured window exceed 25 fps while draining buffered frames.

**Changed-value, readback and restore verified:** all ten palette IDs; distance, reflected temperature, atmospheric temperature, emissivity, transmittance and gain. Original measurement values were restored and checked. Palette was restored to its original value after cycling through all supported IDs.

**Read and same-value setter/readback verified:** eight automatic shutter parameters (enabled, minimum/maximum interval, temperature threshold, protection enabled, minimum manual interval, high/low gain protection thresholds); all ten image parameters; all four overexposure parameters. These tests establish accepted commands and readback, not every setting's visual or protective effect over its entire range.

**Read transactions verified:** all nine device-info selectors; shutter control/position flags; legacy P2 shutter reference; sensor reference; firmware maximum, minimum, extrema, point, line and rectangle results. Firmware temperature words remain raw because their scale differs from the streamed Kelvin/64 plane. The legacy shutter-reference query returned zero; its physical meaning is not validated. Shutter-position flag polarity is preserved rather than guessed.

**One runtime NUC/B-update command accepted**, after the user's explicit approval. Capture continued afterward. Factory temperature calibration, calibration accuracy and shutter timing were not independently measured.

**Rejected by this firmware:** the four extra automatic shutter delay parameters (first/second startup delay and first/second gain-change delay), and SDK shutter-reference opcode `890C`. These methods return explicit errors. Rejected commands no longer poison subsequent queries: each new transaction writes its header, clearing the previous result. A genuine command timeout instead marks the channel unavailable until reconnect, because the old command's state is uncertain.

**Implemented, not hardware-verified:** shutter-control enable/disable, direct shutter open/close, zoom in/out at center or a chosen point, and palette path 1. Do not present these as verified features. `probeCapabilities()` performs an explicit getter-only scan for the current firmware; a readable getter is not evidence that its setter or physical effect has been verified.

The camera emits an all-`0x8000` radiometric plane during startup. `CameraFrame.hasValidRadiometry` marks this unavailable, and measurement APIs throw `sensorNotReady` instead of reporting 238.85 °C. Raw bytes remain available. This only identifies the observed sentinel, not every possible calibration/motion artifact.

## Protocol and reliability

The mailbox uses vendor OUT `41/45`, IN `C1/44`, value `0078`. Standard headers use LE command/parameter and BE payload length; long headers use LE command with BE parameters. Polling checks error bits before accepting ready status. Every transfer and response length is checked. Commands have a five-second driver deadline and bounded 64-byte replies. Unsupported opcodes, out-of-range inputs, wrong tickets and incompatible protocol versions fail explicitly.

Published sources conflict on distance scaling (`128` versus `163.835` counts/metre), emissivity (`127`, `128`, or erroneous `129` descriptions), and shutter-reference opcode. The unit API uses the SDK's 1/128 emissivity/transmittance encoding; distance requires an explicit `DistanceEncoding`; both shutter-reference variants are named. Raw getters retain the original values. No independent radiometric calibration or physical distance-scale validation is claimed.

## Scope exclusions

No SPI/flash writes or erases, ROM/firmware-update resets, persistent configuration saves, defect-map edits, one/two-point factory temperature calibration, or lens/cover recalibration. Those can destroy calibration or require a recovery procedure. Related SDK headers also describe preview routing and alternate Y16 sensor-processing stages; this library keeps the verified composite radiometric UVC mode rather than switching to an unverified format and labeling it Celsius. Standard UVC PROBE/COMMIT and continuous capture are internal to the driver.

This is a camera-library foundation, not a claim of finished product certification. Background/resume, sustained power behavior and broad firmware coverage need further hardening before general distribution.

## Sources and provenance

Protocol constants and behavior were cross-checked against public repositories on October 23, 2026. Our codec and library are original implementations; downloaded third-party source/binaries remain ignored local research material.

- [LeoDJ/P2Pro-Viewer](https://github.com/LeoDJ/P2Pro-Viewer/blob/23887289d3841fdae25c3a11b8d3eed8cd778800/P2Pro/P2Pro_cmd.py): P2-specific mailbox exchanges, device-info lengths, palettes and TPD access (MIT).
- [tlamy/P2Pro-Viewer](https://github.com/tlamy/P2Pro-Viewer/blob/a42d375d7a03dbc011262ee903a3d2f0f403d74f/src/P2Pro.cpp): cross-platform comparison; some byte-order code differs, so not used as unquestioned authority.
- [mbuesch/p2pro-rs](https://github.com/mbuesch/p2pro-rs/blob/726efe5b16748321873946e5e539860d24ae3041/p2pro-hw/src/lib.rs): additional P2 command wrappers and unit handling; no Rust implementation copied.
- [danjulio/iCam Falcon definitions](https://github.com/danjulio/iCam/tree/main/firmware/components/tiny1c): related SDK command IDs and parameter layouts; source explicitly identifies SDK origin. Related-family commands require P2 hardware verification.
- [Tiny-1C SDK header mirror](https://github.com/matbeedotcom/thermal-tiny-1c-usb-control/blob/main/include/falcon_cmd.h): parameter ranges and unit descriptions.
- [HeatPeek](https://github.com/heatpeek/HeatPeek) and [thermal-cat](https://github.com/alufers/thermal-cat): architecture comparison. HeatPeek's P3 shutter protocol is not the P2 protocol; neither viewer's advertised capabilities substitute for a P2 device test.

## Exhaustive settings audit after UI error report

Build 15 ran 2,336 setter/readback trials across 33 setting entries on this P2 Pro. All 29 readable properties were restored and verified before ending. Four shutter-delay getters were rejected and were never mutated. The compact evidence is [camera-settings-validation.json](camera-settings-validation.json). These are acceptance/readback results in the tested camera configuration, not independent validation of physical effects or accuracy.

| Setting | Accepted values tested | Exceptions / scope |
| --- | --- | --- |
| Camera palettes, path 0 | IDs 1, 3–11 | All ten IDs |
| Temporal / spatial noise reduction | 0–3 | Exhaustive |
| Detail enhancement | **0–4** | **5 and 6 rejected** with mailbox 22; related SDK's 0–6 range was wrong for this camera |
| Brightness / contrast / brightness offset | 0–255 | Exhaustive |
| Automatic gain mode | 0–5 | Exhaustive |
| Maximum gain | **0–127** | **128–255 rejected**; related SDK range was wrong |
| Automatic gain enabled | 0–1 | Both values |
| Mirror/flip | 0–3 | All four values; physical coordinate effects not separately characterized |
| Reflected / ambient temperature | Raw 230–373 K | Every integer exposed by the UI; current gain/configuration |
| Emissivity / transmittance | Raw 1–128 | Every integer exposed by the UI |
| Sensor gain | 0–1 | Both values |
| Distance | Raw 32–33 | Changed-value spot check; units remain unresolved |
| Automatic shutter enabled / protection enabled | 0–1 | Both values |
| Minimum shutter interval | 5–60 s | Maximum held at original 60 s |
| Maximum shutter interval | 5–655 s | Minimum held at original 5 s |
| Temperature / gain-protection thresholds, manual interval | Original and neighboring value | Spot checks only; see manifest |
| Four extra shutter delays | None | Getters rejected; not exposed |
| Four overexposure fields | 0 reads back 0 | **Writes of 1 acknowledged, but read back 0. Not established as functional.** Other nonzero values/effects untested; not exposed in UI |

Build 16 applies verified image limits in the Swift API (including DDE 0–4 and maximum gain 0–127), uses the same limit source in the UI, checks overexposure readback instead of treating acknowledgment as success, and records setting name, requested value and actual readback. UI writes reread the actual value even on error. The existing build-12 transport driver is retained; its broader protocol bounds do not override these stricter camera-specific API checks.

App palettes and temperature scale lock are software-only. Camera image-processing parameters control firmware; this audit does not prove whether each also affects the radiometric plane. That plane contains camera-processed temperature estimates, not uncorrected sensor ADC data.


### Measurement compensation and app help (build 22)

The settings audit verified acceptance/readback, not the physical effect of each compensation parameter on the streamed temperature plane. In that audit, emissivity and transmittance both started at raw 128 (1.000); reflected and atmospheric temperature both started at 300 K. These were restored after the audit, but are not a claim about later user changes.

In the usual radiometric model, reflected radiation is weighted by `(1 − emissivity)` and atmospheric emission by `(1 − transmittance)`. At unity those respective terms vanish. This provides a plausible explanation for apparently inactive reflected/ambient adjustments; it does not verify the P2 firmware's compensation implementation. Auto scaling can also hide a change visually. Compare numeric spot readings on a stable scene, with capture running, before drawing conclusions. A controlled physical-effect experiment remains outstanding.

The controls panel now explains every exposed setting, distinguishes software display controls from camera measurement controls, and flags the unity cases beside the corresponding temperature sliders. Compensation help is accessible without a camera. The camera video processing section is removed from the app UI; its library API remains available.

Radiometry references (general principles, not P2-specific behavior):
- [FLIR measurement techniques](https://support.flir.com/docdownload/assets/web/2p5q/en-us/T505000.xml.html): emissivity, reflected apparent temperature, atmospheric absorption/emission and atmospheric temperature.
- [FLIR measurement parameters](https://docs.flir.com/T810664/en-US/latest/s08.html): greater importance of reflected temperature at low emissivity and atmospheric parameters at longer distances.
