# Local alignment and higher-quality snapshots (build 36)

Controls → Enhancements → **High-quality snapshots** is enabled by default and persists across launches. It requires multi-frame super-resolution. The shutter pins the displayed original frame, matching recent history and presentation, then processes one snapshot at a time on a background CPU task. The shutter shows progress; Settings retains the last snapshot's selected/candidate frame counts and processing time. There are no new explanatory paragraphs in Settings.

This first implementation applies better motion alignment to **snapshots**. Live preview retains its existing eight-frame Metal solver and 60 iterations. A separate bounded 24-frame history shares the acquired thermal planes and supplies at most 12 selected frames for a 120-iteration snapshot solve. The output remains 512×384. The snapshot task does not submit work to the preview's GPU queue; CPU contention, capture latency and sustained power still need measurement on the physical iPad.

## Motion and confidence

The existing robust global translation provides an initial match. A 16-sensor-pixel grid then refines local translations on low-pass images using patch gradients. Bounded steps, texture conditioning, forward/reverse consistency, residual improvement and discontinuity rejection protect against uncertain motion. Spatially varying translation approximates small rotation and local movement; it is not a general deformation, parallax or occlusion solution. Frames that fail the initial global match are discarded.

Frame selection combines accepted coverage, low-pass sharpness and subpixel sampling diversity across the scene, always retaining the newest reference. Reconstruction uses the original thermal samples and the existing regularized pixel-area model. Local support requires consistent observations and at least three distinct sampling phases spanning both axes. Low-contrast scenes and smooth patches lack sufficient evidence for inverse reconstruction and retain fallback. Support is feathered inward.

Where snapshot support is zero, the saved result preserves the previously displayed reconstruction exactly; partial support blends into that same preview. If no useful detail is supported or processing fails, the whole displayed preview is saved. This is not a sharpening filter. No edge contrast or pixel-boundary sharpening pass is added.

Frozen captures pin history when Freeze is pressed, so a later shutter press cannot use unrelated live frames. Gaps, reconnects, enhancement changes, dimension changes and completed camera-setting commands reset history. A stale displayed frame without matching history saves its displayed preview. Input sizes, frame counts, continuity and finite values are validated.

The capture still contains the exact original packed frame plus one reconstructed Float32 plane. Gallery's sidebar Super-sampling switch compares native and reconstructed views; recoloring, Photos and PNG exports use the selected view. Measurements always use native sensor values. Normal snapshots do not archive all contributing frames. Capture metadata records selection, support and processing time for diagnosis.

The [Google handheld burst super-resolution research](https://research.google/pubs/handheld-multi-frame-super-resolution/) motivates local registration and confidence-based fusion. This is an independent thermal-specific implementation, not a reproduction of its Bayer/demosaicing pipeline. The observation model still approximates translated box-integrating pixels; camera optical blur and internal processing are uncalibrated.

## Reproduce validation

```sh
./run.sh --test --configuration release
./run.sh --test-burst research/evidence/NEW_PREVIEW_REGRESSION
./run.sh --burst-prototype --synthetic --local-quality --output research/evidence/NEW_SNAPSHOT_QUALITY
./run.sh --capture-burst research/evidence/NEW_RECORDING --frames 100
./run.sh --burst-prototype --local-quality \
  --manifest research/evidence/NEW_RECORDING/manifest.json --end-frame 75 \
  --output research/evidence/NEW_REPLAY
```

Recording accepts 2–250 frames (12 by default). Local replay validates the entire recording and uses the last at most 24 frames ending at `--end-frame` (a one-based count, defaulting to the recording's end). Existing directories are never overwritten. Replay emits the bilinear, old translation, local-only, final snapshot and support planes/images, with identical display limits and a JSON selection/timing report. Original inputs are read only.

All 16 local synthetic cases passed, including independent rotated scene integration, spatially varying motion, noise, moving-object rejection and a smooth noisy patch next to textured objects. The patch check caught noise amplification during development; the local contrast guard resolved it without losing the measured detail gains. In the rotation, local-motion and noisy-rotation fixtures, output thermal RMSE was about 76–77% lower than the old translation result. The rotated-edge fixture improved by about 65%. These are synthetic reconstruction errors, not extra sensor accuracy or a measured increase in optical resolution. The original 11-case CPU/Metal preview suite and packed-frame replay/input checks also passed.

The 48 optimized core tests cover bounded selection, history pinning/reset, exact fallback, archive integrity and CPU/GPU behavior. Simulator integration verifies a frozen HQ capture actually uses matching history, settings persistence, native/super-sampled comparison, unchanged measurements, recoloring, Photos export and rich sharing.

Three original P2 Pro recordings were captured directly on the Mac on 2026-10-24: 12 initial frames, 100 longer-history frames and 100 gently rotating frames. Their original frames and manifests are preserved privately in `~/ThermalReferenceData/`, with provenance and SHA-256 hashes, independently of this worktree. Four windows of the rotation recording and both other recordings can be replayed for future comparisons. Raw recordings, comparison images and detailed evidence are deliberately excluded from Git.

Real recordings have no independent high-resolution ground truth. Replay and visual inspection are useful for artifact checks but do not prove recovered optical detail. Controlled warm-edge/separation targets, held-out motion scenes, physical-iPad snapshot latency/preview contention and sustained heat remain the next quality gates. Calibrating the camera's blur and considering 1024×768 output are separate future work.
