# Changelog

## Unreleased — gallery scale controls (build 59)

- Reuse the live inline scale editor for photos and recordings, including lock, midpoint and endpoint adjustment, and compact numeric labels.
- Persist photo scale lock state while keeping older capture files readable.
- Support recorded, automatic and locked video ranges independently of palette selection.
- Refresh video filmstrip colors and ranges when appearance changes, preserving the playhead position.
- Keep gallery palette menus tappable during preview updates.

## Repository cleanup (build 58)

- Remove unused private USB probes, vendor accessory registration and hidden hardware-audit runners.
- Stop automatic first-frame raw dumps while retaining explicit capture and recording.
- Remove the abandoned Mac browser relay, vendor inspection tools, iPhone log collection and duplicate build wrappers.
- Retain the Mac capture tool for active reconstruction benchmarks under `ThermalProbe/Tools/Capture`.
- Refresh development documentation and ignore local research, camera data and release archives.
- Preserve the working USBDriverKit backend, camera protocol, gallery, palettes, measurements and video processing.

## Current app capabilities (through build 57)

- Direct USB thermal imaging on the tested M4 iPad Pro, with an image-only AVFoundation fallback where supported.
- Custom, editable palettes; point and area measurements; automatic and manual temperature scales.
- Super-sampled previews and captures, camera controls, and a unified photo/video gallery.
- Raw thermal video recording, live timeline scrubbing, editable playback and super-sampled MP4 rendering.

See `deployments/` for historical build records and `docs/` for supported behavior and validation limits.
