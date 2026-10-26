# Thermal burst super-resolution prototype

The offline benchmark and experimental iPad preview share the CPU reference and Metal accelerator in `Sources/ThermalBurst`. Build 31 added an off-by-default **Multi-frame super-resolution** switch under Controls → Enhancements for real-camera evaluation. It temporarily replaces MetalFX, retaining the saved MetalFX preference. Build 35 promotes multi-frame super-resolution to the normal default when no explicit choice is saved, with MetalFX available as an alternative. The user reported excellent real-camera results with the CPU preview; controlled captured-burst comparisons remain outstanding.

## Run

Use a new output directory for each run; existing results are never overwritten. Keep recordings, images and reports in ignored local evidence:

```sh
./run.sh --test-burst research/evidence/burst-quality-01
./run.sh --burst-prototype --synthetic --output research/evidence/burst-quality-02
./run.sh --burst-prototype --synthetic --case fine_lines --output research/evidence/burst-lines-01
```

`--test-burst` runs the full synthetic suite plus packed-frame replay equality, malformed-manifest rejection and output-preservation checks. `--burst-prototype` runs only the requested benchmark or replay. The script compiles optimized Swift and runs the existing MetalFX implementation for comparison when a supported GPU is available. Unsupported MetalFX produces an absent metric, not a fabricated pass; initialization/execution failures on a supported device fail the run. No third-party runtime dependencies are required.

Each case writes grayscale PNGs, Float32 planes, support masks, a synthetic packed-frame burst and JSON metrics. `report.json` records `passed`, whether the whole suite ran, and the outstanding real-camera gate. A failed synthetic gate exits nonzero. The solver parameter range is 2–12 consecutive frames; the benchmark uses eight. The newest frame is the reference.

To replay a saved burst:

```sh
./run.sh --burst-prototype \
  --manifest research/evidence/burst-quality-01/slanted_edge/input-burst/manifest.json \
  --output research/evidence/burst-replay-01
```

Replay emits the reconstruction, bilinear baseline, support mask and MetalFX comparison plus alignment diagnostics. Replay completion does not establish image quality: there is no independent high-resolution ground truth for real recordings. `burst-celsius.f32le` is row-major 512×384 little-endian Float32, a display reconstruction rather than additional measured temperatures. PNG limits are recorded in the replay report. Original input files are read only.

Add `--denoise-preview` to replay the current adaptive display denoiser on the same reconstruction (including fallback). It writes `denoised-celsius.f32le` and `denoised.png`, using the same PNG limits as `burst.png`, and records `previewDenoiseSigma` in the report. Noise estimation uses the newest native sensor plane, matching the app. For longer recordings, copy a consecutive eight-frame window and its manifest into a new local evidence directory before replaying; leave the original recording unchanged.

## Capture real input when the camera is available

Connect the P2 Pro directly to the Mac and run:

```sh
./run.sh --capture-burst research/evidence/burst-real-01
```

The Mac AVFoundation capture tool (`ThermalProbe/Tools/Capture`) warms up for 24 frames, then saves 12 original packed frames and a manifest. It requests the verified 256×384 YUYV format and refuses converted video. Presentation timestamps detect gaps at the requested 25 fps. Incomplete bursts lack a completed manifest; retry into a new directory. This path was compiled/typechecked but has not been physically exercised for burst recording. Mac capture does not prove iPad or iPhone operation. No camera controls or calibration parameters are changed.

Manifest schema:

```json
{
  "schemaVersion": 1,
  "width": 256,
  "height": 192,
  "format": "packed-yuyv-256x384",
  "frames": [
    {"file": "frame-000.yuyv", "sequence": 0, "time": 0.0},
    {"file": "frame-001.yuyv", "sequence": 1, "time": 0.04}
  ]
}
```

Times are increasing seconds in one clock domain. Sequence numbers must be consecutive and gaps cannot exceed 100 ms. Files must be exactly 196,608 bytes, with the original 256×192 video plane followed by the temperature plane. The existing `ThermalFrame` decoder supplies the calibrated temperature words; these are not unprocessed sensor ADC readings. The reader bounds file sizes and rejects paths/symlinks outside the manifest directory.

## Reconstruction

1. Register each original thermal plane to the newest reference. Two low-pass passes reduce aliasing for registration only. Search ±8 sensor pixels on a two-pixel motion grid with sparse guide samples, then refine on denser samples to 1/64 pixel. Coarse and fine costs are never compared against one another. Trim the largest 20% of matching residuals so moving objects do not dominate translation. Ambiguous matches and search-boundary motion are rejected.
2. Compute local consistency weights, expand rejected regions and conservatively veto reconstruction where an accepted frame disagrees. This version models translation only; it does not claim dense optical flow, rotation, scale or parallax support.
3. Require at least three distinct subpixel phases spanning both axes. Repeated frames, flat scenes and one-axis sampling fall back to the newest bilinear frame. Insufficient coverage is also handled per output pixel.
4. Model each translated sensor pixel as an area integral over the 2× grid. Solve a weighted least-squares problem with a weak newest-frame prior and spatial regularization, using 60 normalized gradient/back-projection iterations. Spatial regularization prevents the inverse operation from amplifying noise. There is no sharpening post-pass or generated intermediate frame.
5. Feather reconstruction eligibility inward and apply the palette/display mapping only after solving. Original measurements remain unchanged; build 35 saves the display reconstruction alongside the original sensor frame.

This independent reference solver is simpler than the full [handheld burst method documented in IPOL](https://www.ipol.im/pub/art/2023/460/): it uses a regularized inverse pixel-integration model rather than reproducing that paper's Bayer demosaicing and anisotropic kernel fusion. No reference implementation code was copied. A real camera's optical blur and internal processing may invalidate the assumed observation model.

## Quality gate and current results

The synthetic generator integrates independent continuous scenes by quadrature, adds noise and quantizes to the thermal decoder's 1/64 K grid. Ground truth integrates the same scene over half-sized output cells. This is not a calibrated simulation of the P2 Pro lens or internal processing.

All 11 cases passed on the development Mac: slanted edge, larger translations, a separate higher-noise seed, fine lines, moving object, repeated frames, flat field, scene cut, weak contrast, out-of-range motion and one-axis sampling. Input checks reject malformed/nonfinite planes, duplicates, missing/stale frames and excessive burst length.

| Synthetic case | Bilinear thermal RMSE | Burst thermal RMSE | Change |
| --- | ---: | ---: | ---: |
| Slanted edge | 0.0334 °C | 0.0121 °C | 63.7% lower |
| Larger translated edge | 0.0334 °C | 0.0123 °C | 63.3% lower |
| Higher-noise edge | 0.0392 °C | 0.0276 °C | 29.6% lower |
| Fine lines | 0.3651 °C | 0.0865 °C | 76.3% lower |
| Moving object | 0.0323 °C | 0.0328 °C | 1.4% higher; within the 5% non-regression tolerance |

The slanted edge's 10–90% width is 1.675 sensor pixels for bilinear, 1.000 for reconstruction and 0.975 for ground truth. The known 0.65-cycle/sensor-pixel line amplitude is 0.086 for bilinear, 0.668 for reconstruction and 0.878 for truth. These checks distinguish detail recovery from merely increasing contrast. The primary error metric excludes a 16-output-pixel border; full images and support maps expose border fallback.

MetalFX uses the existing app's 8-bit grayscale color path at fixed 20–40 °C limits, while reconstruction works on floating-point thermal values. Reports therefore include separate equally quantized grayscale output errors. For the slanted edge, these were 0.0404/0.0257/0.0496 equivalent °C for bilinear/burst/MetalFX; for fine lines, 0.3657/0.0894/0.3539. This compares the pipelines, not isolated algorithms or temperature accuracy. Color palettes and iPad rendering remain untested here.

The solver took roughly 0.26 seconds per eight-frame burst on this Mac, excluding scene generation, output encoding and MetalFX. This does not meet a 40 ms budget for 25 fps and is not an iPad performance result. Visual inspection confirmed recovered fine-line spacing and fallback around moving regions in the synthetic outputs. The existing 31 core tests also passed. Physical burst input was unavailable, so **the real-camera gate is NOT RUN**.

## Experimental iPad preview and remaining quality gate

- Capture several independent bursts of slanted warm edges, fine separated objects, slight hand motion, a moving hand/occlusions, low contrast, rotation/parallax and shutter correction. Keep raw recordings local.
- Compare the same inputs under locked display limits against MetalFX and bilinear. Require repeatable improvement in edge placement or resolved separation without visible trails, halos, ringing or heat-pattern distortion. A sharper-looking image or a synthetic pass alone is insufficient.
- Measure the P2 Pro's blur/noise and temporal processing effects. Adjust the observation model and validate on held-out recordings. Add local/coarse-to-fine motion as needed; report unsupported geometry instead of trusting global translation.
- The experimental preview already retains eight consecutive thermal planes before display-frame coalescing and runs one GPU-accelerated solve (or CPU fallback) at a time off the main/capture queues. It resets on gaps, reconnects, mode changes and completed camera-setting commands. Freeze pauses reconstruction and retains the scalar plane for recoloring. No MetalFX/SR stacking is performed.
- Build 32 ports registration and reconstruction to Metal; build 34 measured 23.5 accepted preview updates/s over 40 seconds on the M4 iPad. Sustained rate, memory and heat remain to be measured over longer sessions; USB acquisition rate is not preview rate.
- Measurements and original source data stay at native resolution. Build 35 retains the displayed Float32 reconstruction in rich captures, with a Raw / Super-sampled switch for gallery edits and exports. The full input burst is not archived by a normal snapshot; offline burst recording remains separate.

## Metal acceleration (build 32)

`MetalBurstSolver.swift` contains the shared Metal kernels and a reusable bounded buffer pool. The shader source is embedded so the standalone CLI, SwiftPM tests and Xcode static library compile the same code. Initialization happens once on the background processing queue. GPU setup or command failure disables acceleration for the session and uses the CPU reference; partial GPU output is never published. Invalid input remains an error. The off-by-default settings switch and MetalFX preference behavior are unchanged.

Registration evaluates the same integer search and six subpixel refinement steps. A threadgroup bitonic sort keeps the exact 80% trimmed cost and accumulation order, including ambiguous/textureless rejection. CPU/GPU share the low-pass input, local motion masks, phase diversity, coverage and final feathering. Reconstruction runs the same 60 regularized data-consistency iterations as two compute passes per iteration. Each output pixel gathers its gradient, avoiding floating-point atomics and nondeterministic scatter sums. Metal uses safe floating-point math, and separate encoders establish iteration dependencies. Existing measurements and gallery source data remain native.

The full 11-case synthetic suite passed with identical alignment decisions, support masks and baselines. Maximum CPU/GPU output difference was 0.00000573 °C, below the 0.0001 °C parity gate; this is numerical parity, not a temperature-accuracy claim. The GPU also preserves exact bilinear values wherever support is zero. Tests cover buffer growth/shrinkage, odd image sizes, 2–12-frame inputs, odd/even iteration counts, deterministic reuse, malformed history and injected initialization/execution failures.

A separate warmed fine-line run on the development Mac measured a median **256.1 ms CPU versus 57.2 ms Metal (4.48×)** over three paired runs after warmup. The iterative solve alone measured 88.5 versus 10.1 ms on the first run. These exclude shader initialization, color rendering and artifact output; the full burst time includes registration, masking, upload, GPU waits/readback and blending. They do not establish 25 fps or sustained performance on the iPad. Other workloads, including early fallback on flat scenes, can see less benefit or GPU overhead.

```bash
./run.sh --test-burst research/evidence/NEW_GPU_VALIDATION
./run.sh --burst-prototype --synthetic --case fine_lines --require-gpu --output research/evidence/NEW_GPU_TIMING
MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 ./run.sh --test
```

When a GPU is available, every synthetic case reports CPU/GPU timing and numerical/quality comparisons, plus `gpu.png` and `gpu-celsius.f32le`. `--require-gpu` prevents a CPU-only run from being mistaken for GPU validation. A selected case adds three warm timing pairs. Original packed-frame replay stays on the CPU reference so its byte-identical regression remains stable.

Live `BURST_PREVIEW` report lines count accepted, unfrozen UI updates in five-second windows and report processing time and app-receipt-to-publication age. These are distinct from the `RATE` USB counters and from physical display scanout/sensor exposure latency. Freeze, stale revisions and capture gaps do not count as published updates.

Build 32 was subsequently installed and launched on the physical M4 iPad from pushed source/deployment commit `aa72dd4`. Two five-second live-camera windows reported **14.22 and 13.31 accepted UI updates/s**, **37.0 and 42.7 ms average processing**, and **99.9 and 101.9 ms app-receipt-to-publication age**, with the Metal backend active. Concurrent direct raw USB capture stayed near 25 fps with zero reported gaps, queue drops, packet errors or transfer errors. These are short samples, not sustained heat/power or controlled image-quality validation.

## Preview throughput optimization (build 33)

The live renderer now colorizes only the image it actually displays: a successful 512×384 reconstruction no longer also creates and discards a 256×192 image. `ThermalColorizer` caches palette tables and writes directly into owned RGBA `Data`; the core image-processing target is optimized even in development builds. Existing Double division/truncation is retained exactly, including values on palette-bin boundaries. Extrema still come from native measurements, with no duplicate scan when the tracker already supplies them. Frozen recoloring, native preview and MetalFX share the same color conversion.

Registration uses SIMD register exchanges for the low five sorting-index bits on compatible GPUs, reducing threadgroup-memory traffic and barriers. It still sorts exactly the same errors, sums the lowest 80% in the same order and searches the same shifts. The original sorting kernel remains available for other SIMD widths or compiler memory constraints. Full-size exact registration needs 32 KiB threadgroup scratch; runtimes advertising less (including this simulator's 16 KiB) correctly use CPU reconstruction. No frames, search candidates, rejection tests or refinement iterations are removed.

`BURST_STAGES` diagnostics report color/image rendering, extrema tracking, alignment, local masks, coverage, iterative solve and final blending separately. `BURST_GPU_FALLBACK` records the first initialization/execution failure reason. These complement the existing accepted UI update rate and receipt-to-publication measurements.

Validation: 39 optimized Swift tests passed with Metal API/shader validation, including byte-identical color conversion for all six palettes and bin boundaries, and immutable image storage across subsequent renders. All 11 full-size CPU/GPU quality cases passed with identical alignment/support decisions and the existing numerical tolerance. The burst settings/frozen recoloring and MetalFX control UI checks passed; the simulator burst test correctly used its CPU resource fallback.

Build 33 measured 22.69–24.19 accepted UI updates/s on the physical M4 iPad in three windows containing both reconstructed and fallback frames (32/121, 49/118 and 50/114 enhanced). A fallback-only window reached 25.05 updates/s. Rendering averaged 0.26 ms and extrema tracking 0.08–0.09 ms. Alignment remained about 19 ms; mask cost varied from 5 to 10 ms, making it the next CPU target.

Build 34 retains the reference 5×5 rejection mask exactly using separable horizontal/vertical minimum passes (ten neighbor comparisons instead of 25). Registration and mask consistency share one prefiltered plane, and a bounded cache reuses unchanged planes across adjacent bursts. Cache matches include dimensions, sequence, timestamp and full source values, so replay/reset metadata reuse cannot return stale content. Original CPU filtering remains the numerical reference. Tests compare every mask element including borders and exercise content changes, cache eviction and size changes. No quality settings change.

Build 34 was installed from pushed commit `f609f33` and launched after the user unlocked the iPad. A 40.237-second observation on the physical M4 iPad contained 945 accepted preview updates (**23.486/s**), including 472 reconstructed and 473 existing motion/coverage fallback updates. Five-second windows ranged **22.84–24.71/s**. Average burst processing per window was 30.0–38.9 ms; app-receipt-to-publication age was 41.4–55.2 ms. Color/image rendering was 0.25–0.26 ms and native extrema tracking 0.07–0.08 ms. Exact SIMD registration was active. Direct USB acquisition remained near 25 fps with zero reported gaps/drops/USB errors. These observations improve substantially on the earlier build 32 windows (13–14 updates/s, about 100 ms receipt-to-publication), but the live scenes were not a controlled A/B pair. They do not establish uninterrupted 25 fps under every scene, or sustained heat/power behavior.

An isolated warmed Mac fine-line run measured 259.96 ms CPU versus 42.93 ms Metal median over three repeated pairs. This warm case permits prefilter reuse; the cache also reuses overlapping history during live capture. GPU output still differs from the CPU reference by at most 0.00000573 °C in this fixture.

## Gallery replay and display-quality checks

The CLI also reads `.thermalvideo` files directly through the production reader:

```sh
./run.sh --burst-prototype --video research/evidence/recording.thermalvideo \
  --frame 100 --output research/evidence/NEW_VIDEO_REPLAY
./run.sh --index-gallery research/evidence/COPIED_DOCUMENTS research/evidence/NEW_DATASET
```

`--frame` selects the newest frame of an eight-frame window. Timestamp gaps fail
validation. Video replay includes current temporal/spatial denoising and a bounded
512×384 display image. The unused sensor video plane is not reconstructed or
represented as original data. The source recording is read only.

The synthetic suite additionally checks the complete display pipeline against a
frozen pre-change baseline and independently integrated high-resolution scenes.
See [design, research and dataset policy](../../../docs/SUPER_SAMPLING.md).

## Expanded alignment regression coverage

The current suite adds `panning_edge`, `panning_lines` and `panning_object` to the eleven original cases. These use known signed translations up to 6.8 native pixels, beyond the former accepted range. The tests require correct alignment and detail recovery against independent integrated truth, including local rejection around the moving object. Larger out-of-range motion, flat/repeated frames, weak contrast, scene cuts and one-axis sampling retain their safety gates. Merely increasing the supported-pixel count is not a quality pass.

The app now uses only the 512×384 enhanced raster, with high-quality display interpolation; native 256 rasters keep their original unfiltered presentation. The 1024 scalar resampler remains an offline comparison candidate. The 1024 interpolation metric against bilinear is not a comparison against the former SwiftUI renderer and does not measure additional optical resolution.
