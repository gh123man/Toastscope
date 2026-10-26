# Super sampling: design and validation

The live image retains a 512×384 reconstruction from the original 256×192 thermal plane. Still-gallery rendering and super-sampled exports use 1024×768 scalar interpolation before palette mapping, with high-quality image filtering when fitted to the screen. Final landscape exports were already 1024 pixels wide before this intermediate raster was added. The larger raster does not establish four times the sensor's spatial resolving power. Temperature measurements and saved original planes remain unchanged.

## Research and decisions

| Approach | Application here | Decision |
| --- | --- | --- |
| Robust multi-frame reconstruction | Recover detail from distinct subpixel observations, rejecting motion and occlusion | Retain the current 2× inverse solver and its phase/coverage gates. Reuse its motion estimates for noise reduction. |
| Short temporal denoising | Average independent observations where no reliable SR detail is available | Use at most three prior frames in locally flat, consistent neighborhoods; skip repeated sensor planes. |
| Adaptive spatial denoising | Reduce noise without uniformly blurring edges | Combine noise-debiased local gains with the existing guided response. Pool first and second moments separately and bound corrections to high-contrast small features to one estimated native noise sigma. |
| Higher raster resolution | Improve edge presentation and palette sampling in stills/exports | Use monotonic cubic interpolation in temperature space, with slopes limited to prevent overshoot. Keep the original 512×384 display plane in capture archives. |
| Dense/local registration | Potentially handle rotation, parallax and faster pans | Valuable next experiment; requires independent motion/occlusion validation and an iPad latency budget before enabling. |
| Learned denoising/SR | Potentially improve low-contrast reconstruction | Do not train or ship a model from this small, unpaired collection. Collect independent sessions and establish thermal noise/blur models first. |

[Wronski et al., Handheld Multi-Frame Super-Resolution](https://research.google/pubs/handheld-multi-frame-super-resolution/) motivates using natural subpixel motion and robust observation weighting. Its RGB/Bayer pipeline is not directly equivalent to this camera's already processed temperature words. Our implementation is independently written and retains a simpler translation model.

[Lafenetre et al., Implementing Handheld Burst Super-Resolution](https://www.ipol.im/pub/art/2023/460/) documents alignment, per-pixel robustness, anisotropic fusion, and the limitations of pushing reconstruction beyond 2×. It supports distinguishing extra display pixels from independently verified detail recovery. A previous repository 4× experiment also recorded failed clean-edge/motion comparisons; it has not been promoted here.

[He et al., Guided Image Filtering](https://people.csail.mit.edu/kaiming/eccv10/index.html) motivates edge-preserving local models. [He and Sun, Fast Guided Filter](https://arxiv.org/abs/1505.00996) motivates calculating slowly varying filter coefficients at lower resolution and applying them to the full-resolution signal. Our noise-debiased gains, separately pooled second moments and correction limit are adaptations, not a reproduction of that paper. Pooling only pixel means softened isolated hot features in development tests; keeping second moments and limiting the correction addresses that failure.

[Noise2Noise](https://proceedings.mlr.press/v80/lehtinen18a.html) shows how restoration can be learned from corrupted targets under suitable noise assumptions. Repeated camera output, fixed-pattern noise, scene motion and unknown onboard processing mean adjacent frames cannot simply be treated as independent clean/noisy pairs. [FastDVDnet](https://openaccess.thecvf.com/content_CVPR_2020/html/Tassano_FastDVDnet_Towards_Real-Time_Deep_Video_Denoising_Without_Flow_Estimation_CVPR_2020_paper.html) offers a potential learned temporal-denoising architecture, but an RGB noise benchmark and host timing would not establish thermal accuracy or iPad latency. Neither model is bundled or trained by this change.

## Alignment and display scaling

Registration now searches ±8 native pixels on a two-pixel motion grid using a sparse sampling of the twice-blurred guides, then refines on the original denser grid down to 1/64 pixel. Coarse and fine scores are kept separate; ambiguity compares scores from the same sampling grid. The CPU and Metal implementations share the search schedule and rejection policy. This expands usable translation range without a dense ±8 search at every pixel. Motion at or beyond 7.9 pixels remains rejected. Local consistency masks, their erosion, occlusion vetoes and two-axis phase diversity requirements remain in force. Rotation, parallax and moving subjects are not solved by widening translation search.

Both 512 and 1024 enhanced rasters now request high-quality SwiftUI interpolation. Native 256-pixel images retain the existing unfiltered policy. A larger intermediate raster does not imply better image quality at every display size: bounded scalar interpolation is still a presentation choice, separate from recovery of detail from shifted observations.

## Processing policy

The temporal filter has no persistent recursive state. It uses the current acquisition history, rejects discontinuities and failed alignment, checks each 3×3 neighborhood for residuals and local range, and ignores duplicate planes. Ambiguous/textureless registration permits only a zero-motion hypothesis that must still pass those local checks. Averaging is applied only to the unsupported part of the reconstruction using its feathered support mask. Strong edges and newly appearing hot/cold points are preserved; subtle motion below the noise threshold remains a limitation.

The spatial filter estimates noise from the native grid, caps the estimate at 0.12 °C, computes local moments/coefficient fields on a half-size grid, then filters the full-resolution values. This cap is a tuning limit, not a calibrated camera specification. Near-noise-level structure can still soften, and sensor drift/fixed patterns still require calibration or shutter correction.

Live preview, interactive video scrubbing and playback remain at their existing resolution. Only a settled photo preview or explicit export incurs the 1024×768 interpolation. Photo edits are coalesced before that larger background render. Video export preserves recorded timestamps and does not drop frames to match processing speed. Recoloring does not rerun temporal denoising; archived display planes remain immutable.

## Local test/training dataset

Copy the app's Documents directory to ignored local storage with `devicectl device copy from` using the app-data-container domain. No source file is deleted or changed. Then run:

```sh
./run.sh --index-gallery research/evidence/COPIED_DOCUMENTS research/evidence/NEW_DATASET
./run.sh --burst-prototype --video research/evidence/recording.thermalvideo \
  --frame 100 --output research/evidence/NEW_REPLAY
```

The indexer exports native UInt16 temperature planes and a manifest containing source hashes, timestamps, duplicate flags and unassigned scene/split fields. It can extract originals from historic v3 captures without treating their experimental 4× display reconstruction as ground truth. Failed indexing leaves no completed `dataset.json`; use a new output directory when retrying. Recordings with an incomplete tail must be recovered in the app first.

All derived images, frames, manifests and reports stay in `research/` and outside Git. Assign future training/validation splits by independent scene/session, not neighboring frames. Exclude demo data, account for duplicates, and never use saved enhanced images as clean targets. The present collection supports replay and visual evaluation; it does not establish generalization or provide independent high-resolution thermal truth.

## Validation

Use `./run.sh --test -c release`, `./run.sh --test-burst research/evidence/NEW_SUITE`, and `./run.sh --build-ios`. The burst suite now measures the complete display-denoising path, compares deterministic fixtures with the pre-change display baseline, checks CPU/Metal agreement, and compares bounded cubic versus bilinear presentation against independently integrated 1024×768 synthetic truth.

The original eleven-case synthetic suite was extended with panning-edge, panning-line and panning-object fixtures whose known signed translations reach 6.8 native pixels. All fourteen cases must pass, including alignment accuracy, independent detail/error metrics, occlusion rejection and CPU/Metal parity.

The prior denoising validation measured weak-contrast display RMSE of approximately 0.002621 → 0.001144 °C (56% lower). The other display cases stay within the 5% baseline tolerance; the noisy-edge case increases about 2.5%, a small measured tradeoff rather than a uniform improvement claim. At 1024×768, the slanted-edge comparison is 0.017319 → 0.014548 °C (16% lower) and fine lines 0.227992 → 0.203514 °C (11% lower), relative to bilinear interpolation of the same denoised reconstruction. These are synthetic image-error measures, not thermometer accuracy claims. The bilinear comparison does not establish improvement over the previous application renderer, which already used SwiftUI high-quality interpolation. Offscreen comparisons at equal final output sizes are required when evaluating presentation changes.

With the wider alignment search, weak-contrast display RMSE is approximately 0.001194 °C: 54% below the original spatial-filter baseline and 4.4% above build 61. The filtering implementation remains unchanged, but different accepted alignments change which temporal samples contribute. The other original ten fixtures retain their build-61 display errors.

The core tests cover constant/ramp preservation, interpolation bounds, edge placement, thin lines, isolated hotspots, scene cuts, duplicate evidence, signed translations, discontinuities, immutable measurements and archive round trips. Real-data review and host timings are kept locally with the source recordings. Foreground simulator tests were discontinued at the user's request; no UI-test pass or sustained physical-iPad performance claim is made from those runs.
