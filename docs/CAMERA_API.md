# P2CameraKit

Reusable Swift library and USBDriverKit backend for the USB-C InfiRay P2 Pro (`0bda:5830`) on M-series iPadOS. This is a development-signed personal installation. Hardware capability varies by firmware; a compiled method is not evidence that a camera accepts it.

## Structure and use

- `Sources/P2CameraKit`: public Swift API, async command serialization, capture streams, frame/measurement types.
- `Sources/P2DriverTransport`: public-IOKit adapter with version/length checks.
- `Shared/P2CommandPlan.hpp`: bounded, allowlisted command packet codec shared with native tests.
- `Driver`: continuous asynchronous USB capture plus a polled command transaction state machine. Each call performs at most one control transfer; busy waits yield so USB completions keep running.
- `ThermalProbe` is the diagnostic host. The future app can use the same library without its UI or experimental USB probes.

```swift
import P2CameraKit
let camera = P2Camera()
try camera.connect()
for try await frame in camera.frames() {
    let thermal = try frame.temperatures()
    // frame.raw contains the original 196,608 bytes; no video conversion.
    // Use thermal.celsius, minimum, maximum, center, or frame statistics.
}
// Commands can run concurrently with consumption after capture has started:
let gain = try await camera.gain()
try await camera.setPalette(.ironRed)
camera.disconnect()
```

One frame consumer per camera. Stream delivery buffers the newest three frames; consumers can detect gaps using the driver sequence. The driver separately buffers eight frames and counts overflows. Cancel the stream to stop delivery and close the connection with `disconnect()`. The current driver keeps USB capture running while the camera remains attached; disconnecting an app client is not a camera power-off command. Reconnect cancels stale queued library commands through a session generation check. A submitted command completes or times out; Swift task cancellation before submission is honored.

## Implemented command inventory

The following list describes implementation, **pending build 11 hardware verification**. Getters and setters are separate operations even when grouped below. All setters validate ranges in the driver, before USB I/O. No generic vendor-command or memory-write escape is exposed.

| API / function | Wire command | Parameters |
| --- | --- | --- |
| `deviceInformation` | `8405` | Chip ID, firmware date, qualification, IR sensor info, project info, firmware version, part number, serial number, sensor ID |
| `palette` / `setPalette` | `8409` / `C409` | Paths 0/1; white-hot, iron-red, rainbow 1–5, red-hot, hot-red, black-hot; reserved palette 2 rejected |
| `measurement` / `setMeasurement` | `8514` / `C514` | Distance, reflected temperature, atmospheric temperature, emissivity, transmittance, gain |
| Unit-aware measurement convenience methods | Same | Emissivity, transmittance, Celsius ambient/reflected temperature, high/low gain, distance with explicit encoding |
| `autoShutter` / `setAutoShutter` | `8214` / `C214` | Enabled; minimum/maximum interval; temperature threshold; protection enable; manual minimum interval; high/low gain protection thresholds; two startup delays; two gain-change delays |
| `image` / `setImage` | `8314` / `C314` | Temporal/spatial noise reduction; detail enhancement; brightness; contrast; AGC mode, maximum gain, brightness offset, enable; mirror/flip |
| `overexposure` / `setOverexposure` | `8414` / `C414` | Protection enable; pixel threshold; pixel-count threshold; close delay |
| `shutterState` | `830C` | Enabled/open-closed flags |
| `setShutterControl` | `410C` | Enable/disable shutter control |
| `setShutter` | `420C` | Open/close shutter |
| `calibrateShutter` | `C10D`, parameter 0 | Runtime B/NUC update; no factory OOC write |
| `shutterReference` | `890C` SDK, `840C` legacy | Raw reference value; no unverified Celsius conversion |
| `sensorReference` | `8B0D` | Raw sensor reference value |
| `firmwareMaximum`, `firmwareMinimum` | `8111`, `8211` | Raw firmware temperature words |
| `firmwareExtrema` | `8311` | Raw extrema/coordinate block |
| `firmwareTemperature` | `8611` | One pixel, raw firmware word |
| `firmwareLine`, `firmwareRectangle` | `8911`, `8C11` | Raw firmware statistics block |
| `zoom` | `0112`–`0412` | In/out; 1–4 steps; centered or a specified pixel; path 0/1 |

Frame analysis is independent of firmware measurement commands: original YUYV preview bytes, original radiometric data, Kelvin/64 to Celsius decoding, min/max/center, pixel temperature, and line/rectangle min/max/mean and locations. Library coordinates are zero-based; firmware command coordinates are converted to one-based and bounded to 256×192.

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
