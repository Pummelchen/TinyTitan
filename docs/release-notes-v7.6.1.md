# TinyTitan 7.6.1 LTS

Released 2026-12-08. A patch release for v7.6: multimodal input becomes
discoverable and fast, and the media path accepts arbitrary image, PDF and video
sizes without a client needing to pre-resize them.

## Highlights

- **Clients can discover media support (#37).** `GET /v1/models` now reports
  `context_length`, `max_model_len`, `input_modalities`,
  `architecture.input_modalities`, `capabilities.{vision,video,pdf,tools,reasoning,streaming}`
  and `meta.{n_ctx,multimodal}`, derived from the plugin that claims the install
  and from the vision sidecar actually present. A route without the sidecar says
  `vision: false` instead of writing a text-only prompt into a media turn.
- **`--max-request-mib` (1…256, default 16).** The old 1 MiB body ceiling refused
  a real client image turn with `413 Payload Too Large` before the model saw it.
  Use `--max-request-mib 64` for video clips.
- **The vision tower runs on Metal.** Its GEMMs, softmax and per-head attention
  go through MetalPerformanceShaders, with the CPU implementation kept as the
  oracle (`TINYTITAN_VISION_SCALAR=1` pins it). On one 960 px photo, same flags,
  paired runs: **135.5 s → 24.6 s end-to-end**, vision encode **~118 s → ~7.3 s**,
  max |diff| **9.9e-06**, identical answers.
- **Bounded decoding for arbitrary sizes.** An image is decoded at no more than
  twice its final target edge (ImageIO thumbnail); a video frame is decoded within
  its share of the processor's pixel budget; a PDF page stays at 512 px / 32
  pages. A 48 MP photo and a 4K clip no longer allocate their source bitmap.
- **A container AVFoundation refuses is transcoded once with ffmpeg** and retried
  (the 25-file corpus's `tree.mp4` now answers). ffmpeg is an optional fallback,
  not a runtime dependency.
- **Media attached without a template placeholder is appended** instead of
  refusing the turn; this fixes Cline's `prompt has fewer media placeholders than
  media` error.
- **Twelve client recipes** under `plugins/tinytitan-clients/`, a client × media
  harness (`benchmark/media_client_matrix.py`), and a wiki
  [Multimodal Input](https://github.com/Pummelchen/TinyTitan/wiki/Multimodal-Input)
  page covering capability fields, server flags, attachment shapes and
  troubleshooting.

## Also in this release

- **ANE for media: investigated, not enabled.** The Neural Engine can run the
  LLM's full-attention prefill after media rows are injected, but no shipped
  install carries a sidecar, the measured Qwen 4 sidecar failed the
  identical-output quality gate, the eligibility window only covers chunk-aligned
  prompts above 4,096 tokens, and it is disabled at 256K. The verdict, with file
  references, is `docs/ane-media-prefill-verdict.md`.
- **`benchmark/media_client_matrix.py`** drives a client, a file and a prompt and
  records the answer against the file stem; it is resumable and writes per-client
  JSONL.

## Performance

Measured on this 24 GB M3, one photo (`media_test/photos/e428db98.jpg` (the apple fixture)), same server
flags (`--ram-budget 12G --max-context 32768 --reasoning off`), one request per
arm, two interleaved rounds, answer `Apples` in every run:

| Path | Round 1 | Round 2 | Vision encode |
| --- | ---: | ---: | ---: |
| CPU / Accelerate + scalar attention (7.6) | 135.7 s | 135.0 s | ~118 s |
| Metal (7.6.1) | 25.0 s | 24.3 s | ~7.3 s |

The LLM prefill was ~17 s and decode ~0.33 s in both arms, so the change is the
vision path: 5.5x end-to-end, ~16x on the encode. Text numerics are untouched;
`VisionAttentionParityTests` compares the two paths on the real sidecar (max
|diff| 9.9e-06, mean 1.8e-07).

## Verification

- `tools/lint.sh`: 19/19 on the release commit.
- `ModelCapabilityAdvertisementTests`: 3/3; `VisionAttentionParityTests`: passed.
- `tools/api-feature-check.py --media --video --pdf` against Qwen 4 4E-16R:
  **13/13**, including image, video and PDF (`Red`).
- `media_test/` corpus through the API: all 75 files decoded and answered; 62
  named the exact file stem or a listed synonym, the rest another prominent
  element of the same scene or an action. One clip initially failed AVFoundation
  and answered via the ffmpeg fallback.
- CI on the tagged commit: see the run for this tag (compile/test required,
  CodeQL advisory).
- **Not checked (no input):** `ornith-4`, `inkling2-gguf-q4` and
  `inkling2-nvfp4` are not installed on this machine, so their golden baselines
  are reported not checked, not re-measured. No model was fetched to fill a row.

## Checksum

`tinytitan-7.6.1-macos-arm64.tar.gz` sha256: `SHA256_PENDING`
`tinytitan-7.6.1-macos-arm64.tar.gz` size: `ARCHIVE_BYTES_PENDING` bytes
`tinytitan-lib-7.6.1-macos-arm64.tar.gz` sha256: `LIBRARY_SHA256_PENDING`
`tinytitan-lib-7.6.1-macos-arm64.tar.gz` size: `LIBRARY_BYTES_PENDING` bytes
`tinytitan-7.6.1-tools.tar.gz` sha256: `TOOLS_SHA256_PENDING`
`tinytitan-7.6.1-tools.tar.gz` size: `TOOLS_BYTES_PENDING` bytes
