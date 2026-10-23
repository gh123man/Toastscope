# Thermal for iPad

The camera screen uses original P2 Pro radiometric frames. The image and spot, minimum and maximum measurements come from the same 256×192 temperature plane. Display palettes do not modify camera measurements.

- **Palettes:** Iron, Amber, Arctic, Spectrum, White hot and Black hot. Selection and Celsius/Fahrenheit preference persist across launches.
- **Measurements:** drag anywhere inside the aspect-fitted image to measure a sensor pixel. Orange and cyan markers identify the hottest and coldest pixels. Center the spot or hide extrema in Controls.
- **Scale:** Auto spans the current frame's temperature range (minimum span 0.5 °C). Lock holds the current limits across subsequent frames; temperatures outside the range clip visually but retain their true numerical values.
- **Freeze:** holds the displayed frame and all its measurements while USB capture continues. Palettes, units and the spot can still be changed. Resume returns to live capture. A disconnected live view is explicitly marked as a last frame.
- **Capture:** creates an annotated PNG with the palette, scale limits, min/spot/max and original frame time. It is saved under Files → On My iPad → Thermal Probe → Captures, then opens the share sheet. Canceling sharing does not delete the saved capture.
- **Controls:** emissivity, transmittance, reflected and ambient temperature, sensor gain, automatic shutter correction, minimum/maximum intervals and manual runtime sensor correction. Values are read from the camera; slider changes apply on release and are read back. Busy or disconnected controls are disabled and errors are shown.
- **Advanced video controls:** hardware video palette, temporal/spatial noise reduction, detail, brightness and contrast. These configure firmware image processing. The main view does not consume the camera video plane; whether each firmware image-processing parameter also affects radiometric values has not been independently characterized. App display palettes and scale lock send no camera command.
- **Diagnostics:** measured delivery/USB rate, skipped frames, connection report export and driver settings are available in Controls. The former command audit remains an explicit launch-flag-only development tool.

No firmware flash or factory-calibration writes are exposed. Unsupported shutter delays, unverified shutter positioning/zoom and ambiguous distance units are not exposed in the product UI. All low-level APIs remain documented in CAMERA_API.md. Absolute camera accuracy is not independently calibrated.

## Development checks

`./run.sh --test` covers the thermal decoder, camera library, palette endpoints, scale clipping and sensor coordinate bounds. `./run.sh --build-ios` builds the app. The `ThermalProbeUI` scheme exercises the display workflow in an iPad simulator using the explicit `--demo` mode; synthetic data is always labeled DEMO. Simulator tests do not establish hardware operation.

The USB driver stays at build 12. App build 14 changes presentation and control access; physical frame-rate verification is recorded separately in the deployment record. When backgrounded, the app closes its connection, and starts discovery again on foregrounding; driver USB capture lasts while the camera remains attached.

## What “raw” means here

Each USB frame contains a 256×192 camera-rendered video plane and a 256×192 temperature plane. The driver preserves both. The temperature words are already produced by the camera’s internal processing and calibration; they are not uncorrected sensor ADC readings. The app converts those words to Celsius and applies its own color lookup table.

Display palettes, temperature-scale locking, unit conversion, measurement overlays and freeze are software operations. Scale locking holds the temperature-to-color bounds; it neither freezes acquisition nor clamps the numerical measurements. Camera gain, shutter correction and measurement compensation are commands to the camera. Acceptance/readback of a command does not establish its physical accuracy or prove which internal processing stages it influences.
