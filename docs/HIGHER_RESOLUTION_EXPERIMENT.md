# 1024 × 768 snapshot experiment

Status: **offline only; quality gate failed.** The existing 512×384 snapshot PR is independent of this experiment. No new app setting, capture format, live-preview change or device deployment is included.

The prototype directly reconstructs a 4× grid from original 256×192 thermal samples. It compares that output against both bilinear and Catmull–Rom bicubic resizing of the current 2× HQ snapshot. Increasing pixel count alone is not evidence of additional optical detail.

## Method

- Use the same bounded 24-frame input, global registration and local patch refinement as the snapshot path. The existing 2× solve selects up to 12 useful frames; the offline 4× solve may use all 24 consistent candidates.
- Model each shifted sensor pixel's area integral over a 5×5 footprint on the output grid. Run 240 regularized CPU iterations using the current resized snapshot as the prior.
- Require the existing 2× confidence mask plus coverage from at least eight distinct quarter-pixel phase bins, spanning at least three rows and columns. This is a conservative heuristic, not proof that all 16 output unknowns per sensor pixel are independently constrained.
- Estimate spatial noise from median high-pass residuals in low-gradient regions. Above 1.5 native quantization steps of estimated sigma, or without enough smooth samples, retain the current result. This estimate is uncalibrated and must not be interpreted as measured camera NETD.
- Preserve the resized current snapshot bit-for-bit where support is zero. No sharpening post-pass or invented frames are used.

All new reconstruction and benchmarking code lives under `Prototype/Burst`, outside the application target. The sole shared solver change makes the existing local-field helper internally accessible to the CLI; its algorithm is unchanged.

## Results on the development Mac

The generator integrates continuous scenes independently of the reconstruction operator, quantizes the original sensor samples and uses a separate noise seed. It supplies 24 frames with a deliberately favorable set of quarter-pixel phases. Errors below compare every output to the same 1024×768 ground truth, excluding an eight-sensor-pixel border.

| Synthetic scene | Bilinear resize of 2× RMSE | Bicubic resize of 2× RMSE | Direct 4× RMSE | Outcome |
| --- | ---: | ---: | ---: | --- |
| Slanted edge | 0.01558 °C | 0.01345 °C | 0.01437 °C | 6.8% worse than bicubic; gate fails |
| Fine lines, 0.65 cycles/sensor pixel | 0.22124 °C | 0.16900 °C | 0.04807 °C | About 72% lower error than bicubic |
| Rotating fine lines | 0.21910 °C | 0.16643 °C | 0.05971 °C | About 64% lower error than bicubic |
| Lines above 2× output Nyquist, 1.25 cycles/sensor pixel | 0.38128 °C | 0.38157 °C | 0.37898 °C | Less than 1% improvement |
| Noisier edge | 0.02275 °C | 0.02495 °C | 0.02275 °C | Noise guard preserves current output exactly |
| Smooth noisy patch beside texture | 0.01290 °C | 0.01326 °C | 0.01320 °C | Within tolerance, no useful gain |
| Moving object | 0.04117 °C | 0.03682 °C | 0.04255 °C | 15.6% worse than bicubic; gate fails |

The complete 13-case suite passes 11 cases and fails the edge and moving-object non-regression checks against bicubic. Flat, repeated, one-axis, scene-cut, large-motion and low-contrast inputs fall back exactly. The command deliberately exits nonzero while these failures remain. These are reconstruction errors in synthetic thermal units, not improvements in temperature measurement accuracy.

An initial version without the noise guard raised the noisy-edge error from 0.02275 to 0.03458 °C. The final guard avoids that amplification by retaining the current output; it does not solve the underlying noise problem. The stronger bicubic control also removed the initial impression that direct 4× consistently improves clean edges.

An accepted full-resolution reconstruction took roughly 6–8 seconds on this Mac (the initial edge run took about 9 seconds), including the 2× comparison solve. These are development observations, not warmed statistical benchmarks or iPad timing. Fallback returned in roughly 0.05–1.8 seconds depending on registration work. No live-preview performance claim is made.

## Saved camera recordings

All three original recordings were reused without changes: the initial burst, the longer history and four windows from the gentle-rotation recording. Before the noise guard, only two windows had more than a negligible supported area, and both were below 1% of output pixels with support above 0.5. Most camera movement did not supply the stricter phase coverage required by this experiment.

With the final guard, all six windows retain the current 2× result resized to 1024×768. Their estimated spatial noise is about 0.062 °C under this uncalibrated estimator, above the conservative 0.0234 °C threshold. Thus the final experiment demonstrates **no added detail on these saved camera recordings**. This may include scene texture, fixed-pattern effects and internal camera processing; it is not a calibrated sensor-noise measurement. There is no independent high-resolution ground truth for these recordings.

Original recordings, comparison images, raw output planes and detailed reports are preserved privately in `~/ThermalReferenceData/`, outside Git and the disposable worktree.

## Reproduce

```sh
# Complete quality evaluation; currently exits 1 for the two documented regressions.
./run.sh --burst-prototype --synthetic --higher-resolution \
  --output research/evidence/NEW_4X_QUALITY

# A case with a measured synthetic improvement.
./run.sh --burst-prototype --synthetic --higher-resolution --case fine_lines \
  --output research/evidence/NEW_4X_LINES

# Read a saved recording; inspect its final 24-frame window or choose an end frame.
./run.sh --burst-prototype --higher-resolution \
  --manifest /path/to/recording/manifest.json --end-frame 75 \
  --output research/evidence/NEW_4X_REPLAY

# Exact packed-frame replay, invalid-window/recording rejection and output preservation.
python3 ThermalProbe/Prototype/Burst/test_higher_resolution_io.py \
  ThermalProbe/.dist/burst-prototype/burst-prototype \
  research/evidence/NEW_4X_QUALITY/slanted_edge
```

Every output directory must be new. Reports contain both resize baselines, direct reconstruction error when truth is available, confidence, noise estimate, fallback reason and elapsed time. An unavailable noise estimate is represented by -1. All output planes are row-major 1024×768 little-endian Float32 Celsius for display only. PNGs share recorded display limits. Real replay success is not a quality pass.

The 48 optimized core tests with Metal validation and an iOS build pass. The new 24-frame replay is byte-identical to the synthetic reconstruction, including both resized controls and support. The reader rejects invalid window ends and discontinuities before the selected suffix, and preserves existing outputs.

## Next decision

Keep 512×384 as the shipping output. Before offering higher-resolution capture, measure the camera's spatial noise and edge-spread response using controlled targets and validate on separate recordings. Then evaluate a calibrated noise/blur model and potentially an intermediate 768×576 grid. Require a repeatable improvement over good resizing on real object boundaries and moving scenes, followed by iPad latency and memory measurements. The present results do not justify a 4× UI switch or a live-preview port.
