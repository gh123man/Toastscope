# Thermal for iPad

The camera screen uses original P2 Pro radiometric frames. The image and spot, minimum and maximum measurements come from the same 256×192 temperature plane. Display palettes do not modify camera measurements.

- **Palettes:** Iron, Amber, Arctic, Spectrum, White hot and Black hot. Spectrum is the default (applied once on upgrade); subsequent palette choices and Celsius/Fahrenheit preference persist across launches.
- **Measurements:** drag anywhere inside the aspect-fitted image to measure a sensor pixel. Orange and cyan markers include temperature labels. Each marker holds its previous sensor pixel while that pixel stays within 0.2 °C of the current extreme, reducing noise-driven jumps. Its label always shows the actual temperature at the marked pixel; the main min/max readings remain the exact frame extremes. Center the spot or hide extrema in Controls.
- **Scale:** Auto spans the current frame's temperature range (minimum span 0.5 °C). Lock holds the current limits across subsequent frames; temperatures outside the range clip visually but retain their true numerical values.
- **Freeze:** holds the displayed frame and all its measurements while USB capture continues. Palettes, units and the spot can still be changed. Resume returns to live capture. A disconnected live view is explicitly marked as a last frame.
- **Capture:** saves an annotated PNG directly to the system Photos library, with the displayed orientation, palette, scale limits, marker labels, min/spot/max and original frame time. The first capture requests add-only Photos permission; the app does not request permission to read existing photos. A visible confirmation appears only after PhotoKit reports success. Denied permission offers a Settings button; failed writes show an error.
- **Orientation:** the image counteracts interface rotation for the directly mounted camera, with matching touch coordinates and upright labels. All four interface orientations are supported. Frozen and disconnected frames retain their capture orientation. This handles quarter-turn device orientation changes, not continuous horizon leveling or independent rotation on a cable.
- **Connection:** while the app is active, stalled frames mark the last image disconnected after 2.5 seconds. Discovery retries at most every three seconds while offline, without restarting healthy capture. Backgrounding cancels pending permission/discovery callbacks.
- **Controls:** open in the side panel, leaving the thermal image visible (in narrow windows they appear inline below it). Controls include emissivity, transmittance, reflected and ambient temperature, sensor gain, automatic shutter correction, minimum/maximum intervals and manual runtime sensor correction. Values are read from the camera; slider changes apply on release and are read back. Busy or disconnected controls are disabled and errors are shown.
- **Advanced video controls:** hardware video palette, temporal/spatial noise reduction, detail, brightness and contrast. These configure firmware image processing. The main view does not consume the camera video plane; whether each firmware image-processing parameter also affects radiometric values has not been independently characterized. App display palettes and scale lock send no camera command.
- **Diagnostics:** measured delivery/USB rate, skipped frames, connection report export and driver settings are available in Controls. The former command audit remains an explicit launch-flag-only development tool.

No firmware flash or factory-calibration writes are exposed. Unsupported shutter delays, unverified shutter positioning/zoom and ambiguous distance units are not exposed in the product UI. All low-level APIs remain documented in CAMERA_API.md. Absolute camera accuracy is not independently calibrated.

## Development checks

`./run.sh --test` covers the thermal decoder, camera library, palette endpoints, scale clipping and sensor coordinate bounds, every pixel through all four rotation/inverse mappings, and extrema noise hysteresis/moving targets. `./run.sh --build-ios` builds the app. The `ThermalProbeUI` scheme exercises the display workflow in an iPad simulator using the explicit `--demo` mode; synthetic data is always labeled DEMO. Simulator tests do not establish hardware operation.

The USB driver stays at build 12. App build 17 adds orientation-aware presentation, inline controls, automatic reconnection, Photos capture and stabilized extrema labels; validation and outstanding physical checks are recorded in the deployment record. When backgrounded, the app closes its connection, and starts discovery again on foregrounding; driver USB capture lasts while the camera remains attached.

## What “raw” means here

Each USB frame contains a 256×192 camera-rendered video plane and a 256×192 temperature plane. The driver preserves both. The temperature words are already produced by the camera’s internal processing and calibration; they are not uncorrected sensor ADC readings. The app converts those words to Celsius and applies its own color lookup table.

Display palettes, temperature-scale locking, unit conversion, measurement overlays and freeze are software operations. Scale locking holds the temperature-to-color bounds; it neither freezes acquisition nor clamps the numerical measurements. Camera gain, shutter correction and measurement compensation are commands to the camera. Acceptance/readback of a command does not establish its physical accuracy or prove which internal processing stages it influences.
