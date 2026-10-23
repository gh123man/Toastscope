# P2 Pro on iPhone: investigation and test tools

Investigation date: October 23, 2026. Target: the user's USB-C InfiRay P2 Pro and stock iOS 27, preferably directly connected.

**The camera works, and a Mac-hosted live relay works. Direct USB-C operation on the target iPhone remains unverified.** The inspected official iOS app uses ExternalAccessory, not a bundled generic USB driver. Existing platform evidence strongly disfavors a software-only direct solution on a stock iPhone. This is not a claim of universal impossibility.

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

## Remaining direct-connection experiment

The user asked to continue without their phone for now. No new phone test or installation has occurred. The Mac's saved paired-device record is an iPhone 17 Pro; its cached version was 26.5.1 from an old connection, **not a current reading**. The user reports iOS 27. A pre-existing OpenP2Pro log dated June 6, 2026 contains zero external cameras, but does not establish the current OS or physical attachment conditions. It is preserved as historical evidence only.

`ThermalProbe` is a new diagnostic app, separate from the existing `/Users/brian/dev/open-p2-pro` project, which was not modified. It records:

1. Hardware model, runtime OS version, and timestamp.
2. Camera authorization, built-in and external AVFoundation discovery.
3. ExternalAccessory devices and protocol strings.
4. A dynamic IOKit diagnostic matching **only** `0bda:5830`, including matching and user-client-open return codes. It performs no USB transfers or firmware writes, and requests no private entitlements.
5. If a suitable camera becomes accessible, actual raw-frame capture and decoded temperatures.

When the phone is available:

1. Commit and push the deployment source/record before installing, per the user's global deployment instruction. No GitHub repository or deployment was created in this offline investigation.
2. Generate the project, select the user's signing team, and install on the unlocked phone. The current build is unsigned. Use Xcode compatible with the phone's actual OS; the installed SDK here is 26.2, so any iOS 27 linked-SDK behavior may require a newer Xcode.
3. Scan with the camera absent, then attach the camera directly and scan again. Keep the phone unlocked and satisfy its normal wired-accessory permission prompt if shown.
4. Export `ThermalProbe-report.txt`; compare both runs. A known-good UVC webcam and a powered hub are useful controls if absence could be power/cable related.
5. If external discovery succeeds, require live 256×384 YUYV frames and plausible changing temperatures before calling it working. If only IOKit opens, implement and test actual streaming before drawing a success conclusion. Zero registry matches alone can mean filtering or disconnection, and are not proof of impossibility.

The app's lower-level probe is deliberately experimental. Success finding a symbol or opening a user client is not success reading USB endpoints. A rejected default user-client open does not exhaust all undocumented possibilities. No speculative entitlement bypass or jailbreak has been installed.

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
| Same camera, direct iPhone, ordinary sideloaded app | Strong evidence against; exact iOS 27 runtime test remains |
| Same camera, suitable iPad | Apple supports UVC there; exact P2 raw-format behavior still needs device testing |
| Same camera, Mac relay → iPhone browser | Mac capture and browser relay verified; target-phone/LAN test remains |
| Lightning/MFi camera variant + appropriate adapter | Different hardware transport; not a software conversion of this camera |
| Camera firmware rewrite / hidden alternate mode | No verified safe procedure found. Current descriptors do not prove what hardware is physically absent or every possible firmware mode. No firmware written |
| Jailbreak | Not an established route for this target. [Dopamine's published supported versions](https://github.com/opa334/Dopamine) do not include iOS 27. This is not proof that every possible exploit is impossible |

## Local development

Requirements: Xcode, Apple's Python 3, and XcodeGen (`brew bundle`). Descriptor probing additionally uses Homebrew libusb, already installed on this Mac. No third-party Python packages are required for the relay.

```bash
./run.sh --capture            # save a real 256×384 frame
./run.sh --test               # thermal decoder tests
./run.sh --build-ios          # build unsigned; no installation
```

`ThermalProbe/project.yml` is the Xcode source of truth. Generated project/build products are ignored. Raw captures, downloaded sources, extracted proprietary app material and local logs remain under gitignored `research/`; they must not be uploaded with source commits. Auth/session tokens are not persisted in the repository. `research/tools/inspect_vendor.sh` reproduces the metadata inspection using the user's installed app.
