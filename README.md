<p align="center">
  <img src="ThermalProbe/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Toastscope app icon" width="160">
</p>

<h1 align="center">Toastscope</h1>
<p align="center">Turn your iPad into a thermal camera with the USB-C InfiRay P2 Pro.</p>

<h2 align="center"><a href="docs/DEVELOPMENT.md#install-on-ipad">Build locally for iPad</a></h2>
<p align="center">iPadOS 17+ · Direct USB capture verified on M4 iPad Pro</p>

<p align="center">
  <img src="docs/media/screenshots/camera.webp" alt="Thermal image of a lit stove burner in Toastscope’s Spectrum palette with spot readings and a temperature histogram" width="1000">
</p>
<p align="center"><sub>Real thermal image in iPad Simulator. Temperature readings are simulated.</sub></p>

<details>
<summary>Measure an area and change the palette in the gallery</summary>
<img src="docs/media/screenshots/gallery.webp" alt="The same burner in the Iron palette with minimum, average and maximum temperatures for the selected area" width="1000">
</details>

## Highlights

- Plug the camera directly into your iPad. Once installed, Toastscope works without a Mac or Wi-Fi.
- Tap to check a temperature, drag to measure an area, or follow the hottest and coldest spots as they move.
- Choose from six palettes or make your own. Lock the scale so the same color means the same temperature across shots.
- Use 2× super-sampling for a clearer view while keeping measurements at the original sensor resolution.
- Save photos and record thermal video. Reopen either in the gallery to measure and recolor it after the camera is unplugged.
- Share clean or annotated PNGs, render MP4s, or send the original thermal files for further editing.

## Get started

Toastscope doesn’t yet have the DriverKit entitlements required for App Store distribution. **You’ll need to build it locally on a Mac and deploy it to your iPad with Xcode.**

1. Follow the [installation guide](docs/DEVELOPMENT.md#install-on-ipad) to sign the app and its USB driver.
2. In Toastscope, go to **Settings → Connection → Open driver settings** and enable **Toastscope USB Camera**.
3. Reconnect the P2 Pro and tap the image to take your first reading.

Direct USB capture on iPhone is unsupported. Toastscope is an independent project with no affiliation with or endorsement from InfiRay.

[iPad guide](docs/IPAD_APP.md) · [Development](docs/DEVELOPMENT.md) · [Hardware validation](docs/DEVELOPMENT.md#verified-results-and-remaining-hardware-tests)
