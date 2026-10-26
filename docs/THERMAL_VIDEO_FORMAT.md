# Thermal recording format, version 1

Extension: `.thermalvideo`. Integers are little-endian. The stream contains no audio, executable content, compressed archives, or external file references.

| Field | Bytes | Meaning |
| --- | --- | --- |
| Magic | 8 | ASCII `THERMOV1` |
| Header length | 4 | UInt32; maximum 2,000,000 |
| Header | variable | JSON `ThermalVideoHeader`: version, UUID, date, demo flag, metadata, initial `CapturePresentation`, PNG thumbnail |

Each appended frame follows:

| Field | Bytes | Meaning |
| --- | --- | --- |
| Record length | 4 | UInt32 payload size, excluding this field |
| Presentation time | 8 | IEEE 754 Double seconds from the first recorded frame, using monotonic app receipt time |
| Presentation length | 4 | UInt32, maximum 65,536 |
| Presentation | variable | JSON `CapturePresentation` with palette definition, scale, orientation, spot, area and overlay settings |
| Temperature plane | 98,304 | 256 × 192 little-endian UInt16 words; Celsius = word / 64 − 273.15 |

Record length must equal 12 + presentation length + 98,304. Timestamps must be finite, nonnegative, strictly increasing, and no greater than 24 hours. Readers cap the index at 2,160,000 frames. Header and per-frame presentations are validated before use. The preview PNG is capped at 1 MB; metadata count and text sizes are bounded.

There is no required footer: after an interrupted write, readers ignore only an incomplete trailing record and expose all complete preceding records. Invalid lengths/timestamps fail validation rather than causing unbounded allocation or seeking. Indexing stores byte offsets and times, not pixel data. Writers sync at least every 25 frames and again on finalization. No durability guarantee is made for bytes still buffered when the device loses power.

The original sensor video plane is intentionally omitted. The existing `ThermalFrame` adapter uses a zero-filled unused video plane to feed the common temperature measurement and reconstruction APIs. It must not be exported or described as an original full camera frame. Imported files are validated record by record and assigned a new UUID. Display edits and rendered MP4s do not overwrite source thermal recordings.
