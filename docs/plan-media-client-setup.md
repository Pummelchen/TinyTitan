# Plan: issue #37 — multimodal client setup and capability discovery

Status: active (2026-12-07). Owner: here. Tracker row: TT-151.

Issue: <https://github.com/Pummelchen/TinyTitan/issues/37> — a pi agent user sets
`"input": ["text", "image"]` on the Qwen 4 model, sends an image, and gets a
"model doesn't support image input" error. The server's own
`tools/api-feature-check.py --media --video --pdf` passes 13/13 on this Mac, so
the defect is not the model path; it is what a client can learn before it sends,
and what the documentation says about configuring one.

## Task list

1. Reproduce #37 with the client named in the report (pi 1.8.0) against the
   installed Qwen 4 4E-16R route; capture the exact request and error.
2. Audit what each target client reads to decide a model is multimodal
   (pi, OpenCode, Zed, Claude Code, Codex) against `GET /v1/models`.
3. Design the capability metadata TinyTitan should advertise: context,
   max output, input modalities, tools, reasoning, per route and per alias.
4. Implement it in the OpenAI shape and the Anthropic shape, gated per install
   (vision only with a sidecar; video per plugin; PDF via the image path).
5. Pin it with unit tests for every shipped route, aliases and a no-sidecar
   install; keep the facade allowlist unchanged.
6. Verify image, video and PDF on chat, Responses and Anthropic surfaces,
   including the negative cases (remote URL, wrong MIME, system-role media).
7. Close any real input-shape gap a client sends that the server refuses.
8. Install and pin Zed, pi, Claude Code and Codex (OpenCode already present).
9. Configure every client for the local server and verify model listing + text.
10. Attach image and PDF through each capable client; record a client × media
    matrix with the exact command and answer.
11. Ship tested client configs: update `plugins/opencode-tinytitan/`, add pi,
    Zed, Claude Code and Codex recipes.
12. Inventory the user-facing setup parameters (RAM budget, context, KV bits,
    slots, concurrency, reasoning, media) and make sure the server exposes what
    a client needs; document defaults per install.
13. Wiki: a Multimodal Input page with per-client recipes, plus updates to
    Home, Model Support, Cookbook and the server page; this is the answer to #37.
14. Repository docs: `docs/server-api.md`, the plugin media contract, README if
    its matrix statement needs it.
15. Tracker: add TT-151 for #37, close it with evidence, update the status table.
16. Gates: targeted tests, full serial suite, all 19 lint checks,
    api-feature-check 13/13, golden baseline unchanged.
17. Commit and push `main`, then push the wiki; confirm CI.
18. Housekeeping: remove scratch captures and stop the server this task started.

## Audit of the list (what was missing)

- Multi-model serving (`--models-dir`) and the `-fast` alias must advertise the
  same capabilities as the base id; added to task 3/4.
- The OpenCode config's default model is Ornith, whose install is not on this
  Mac; the shipped example must not send a user to a missing model (task 11).
- Video has no client-side attachment path in any of the five clients; the
  matrix must say "API only" rather than imply otherwise (task 10).
- Anthropic PDF arrives as a `document` block, which is already mapped; the
  test matrix must cover it rather than assume the OpenAI `file` part (task 6).
- A capability claim must never be static: an install without the vision
  sidecar must report text-only (task 4/5).

### 2026-12-07 — request-body ceiling and client prompt weight

Two product facts came out of the first client probes:

- `TinyTitanHTTPServer.maximumBodyBytes` was **1 MiB**, so Codex's image turn
  was answered `413 Payload Too Large` before the model saw it. The ceiling is
  now `--max-request-mib` (default 16, range 1...256); the default was raised
  because every media turn carries a base64 image beside the client's prompt and
  tool definitions.
- Claude Code's `/v1/messages` body for one 100 KB JPEG is 157 KB and
  `/v1/messages/count_tokens` reports **10,791 tokens** for it. At the measured
  prefill rate on this M3 (~13-15 tok/s) that is 12-14 minutes per image, so a
  25-image sweep through Claude Code alone is hours. The API-level sweep (short
  prompts) is the affordable full-corpus check; the client sweep is a spot check
  per modality, and the harness reports the wall time per row.

### 2026-12-07 — the cost is the vision tower, and it is CPU-bound

A stack sample of a slow `bird.pdf` request (13 minutes and counting) is 50%
inside `VisionEncoder.encode` → `VisionTower.attention`, i.e. the 27-block tower
is running on the CPU (this M3 has no Apple10 MPP, so the tensor-op path is the
fallback). Measured per PDF page: 64 s, 95 s, 134 s, 196 s on the first four,
and a denser page can take much longer. Image requests are seconds once warm.
This is the dominant cost of the corpus, not prefill: 25 PDF pages are hours of
vision encoding on this host. The API matrix runs to completion in the
background; client spot checks use one file per modality.

### 2026-12-08 — the vision tower moves to Metal: 5.5x end-to-end

The tower's GEMMs and per-head attention now run through MetalPerformanceShaders
(`VisionMetal`), with the CPU implementation kept as the oracle and fallback
(`TINYTITAN_VISION_SCALAR=1` pins it). The GPU path uploads each weight once and
releases the Swift array, so it does not hold the 893 MB sidecar twice.

Same image (`media_test/photos/e428db98.jpg` (the apple fixture)), same server flags
(`--ram-budget 12G --max-context 32768 --reasoning off`), interleaved two rounds,
one request each, answer `Apples` in every run:

| Path | Round 1 | Round 2 | Vision encode |
| --- | ---: | ---: | ---: |
| CPU / Accelerate + scalar attention | 135.7 s | 135.0 s | ~118 s |
| Metal (MPS GEMM + softmax + attention) | 25.0 s | 24.3 s | ~7.3 s |

LLM prefill was ~17 s and decode ~0.33 s in both, so the change is the vision
path: **5.5x end-to-end, ~16x on the encode**.

Quality: `VisionAttentionParityTests` runs the same 27-block tower on both paths
against the real sidecar. Max |diff| 9.9e-06, mean 1.8e-07 over the 256-token
output (the CPU oracle's own float32 summation-order noise), and the corpus
answers are unchanged.

### 2026-12-08 — bounded decoding for arbitrary media sizes

The decode paths now bound work by the model's own budget instead of the
source file's:

- **Images** (`VisionImage.patches`): the source header gives the pixel size;
  the processor's `smart_resize` chooses the grid first, then the pixels are
  decoded at no more than **twice that target edge** via ImageIO thumbnailing
  (`CGImageSourceCreateThumbnailAtIndex`, no EXIF transform, matching PIL's
  `Image.open`). A 48 MP photo no longer allocates a full RGBA bitmap before
  the tower sees it; a source already within 2x keeps the exact previous path.
- **Video** (`VideoFrameSampler`): `AVAssetImageGenerator.maximumSize` is set
  from the per-frame share of `VideoPreprocessor.defaultMaxPixels`, with a 2x
  supersample and a 256...2048 px bound. A 4K clip is decoded at a few hundred
  pixels per frame, never at 3840x2160 per sampled frame.
- **PDF** (`PDFPageRenderer`): already bounded at 512 px on the long edge and
  32 pages; unchanged.

All of it is native (ImageIO, AVFoundation, CoreGraphics); **ffmpeg is not a
runtime dependency** and no media is staged outside the process's temp dir.

### 2026-12-08 — result (commit ee4fb98)

The corpus ran to completion on the Metal build: all 75 files decoded and
answered. 62 named the exact file stem or a listed synonym; the rest named
another prominent element of the same scene (`Street` for `car.jpg`, `Robin`
for `bird.jpg`) or an action (`Typing`, `Pouring`) — model answers, not media
failures. `tree.mp4` initially failed AVFoundation and now answers through the
ffmpeg fallback. `api-feature-check --media --video --pdf` is 13/13 after the
media refactor.

Client evidence on the same image: **pi passes** (`Apples`); **Cline's 400 is
fixed** (media a template leaves unmarked is appended and read); **Qwen Code
stalls a single-sequence server** because it opens a streaming request and a
second non-streaming one concurrently — the client shape is recorded on the
wiki as a known gap. The remaining clients ship tested-config recipes but were
not all exercised end-to-end in this pass.

## Client matrix (the 12 terminal agents on this Mac, 2026-12-07)

| # | Client | Binary | Version | Attachment path |
| --- | --- | --- | --- | --- |
| 1 | OpenCode | `opencode` | 2.4.5 | `run --file` |
| 2 | Claude Code | `claude` | 2.1.337 | stream-json image/document blocks |
| 3 | Codex CLI | `codex` | 0.174.0 | `exec -i` (images) |
| 4 | Pi | `pi` | 1.8.0 | `@file` (images) |
| 5 | Qwen Code | `qwen` | 0.19.2 | `@file` + OpenAI endpoint |
| 6 | Cline CLI | `cline` | 3.0.76 | prompt mention / read tool |
| 7 | Goose | `goose` | 1.62.0 | read tool |
| 8 | Aider | `aider` | 0.86.2 | positional file |
| 9 | Codewhale | `codewhale` | 0.10.4 | prompt mention / read tool |
| 10 | Continue CLI | `cn` | 1.5.47 | `@file` |
| 11 | Crush | `crush` | 0.105.0 | prompt mention |
| 12 | OpenHands | `openhands` | SDK 1.21.0 | read tool |

The corpus is `media_test/`: 25 subjects, each a JPEG (420–960 px), a one-page
PDF and a ~5 s H.264 clip, named by CRC32 so a file name cannot leak the
answer. The harness is `benchmark/media_client_matrix.py`; it checks the
model's answer against the subject `media_test/manifest.json` records for that
fixture and records `PASS`/`FAIL` per row.

## Evidence log

### 2026-12-07 — request-body ceiling and client prompt weight

Two product facts came out of the first client probes:

- `TinyTitanHTTPServer.maximumBodyBytes` was **1 MiB**, so Codex's image turn
  was answered `413 Payload Too Large` before the model saw it. The ceiling is
  now `--max-request-mib` (default 16, range 1...256); the default was raised
  because every media turn carries a base64 image beside the client's prompt and
  tool definitions.
- Claude Code's `/v1/messages` body for one 100 KB JPEG is 157 KB and
  `/v1/messages/count_tokens` reports **10,791 tokens** for it. At the measured
  prefill rate on this M3 (~13-15 tok/s) that is 12-14 minutes per image, so a
  25-image sweep through Claude Code alone is hours. The API-level sweep (short
  prompts) is the affordable full-corpus check; the client sweep is a spot check
  per modality, and the harness reports the wall time per row.

### 2026-12-07 — the cost is the vision tower, and it is CPU-bound

A stack sample of a slow `bird.pdf` request (13 minutes and counting) is 50%
inside `VisionEncoder.encode` → `VisionTower.attention`, i.e. the 27-block tower
is running on the CPU (this M3 has no Apple10 MPP, so the tensor-op path is the
fallback). Measured per PDF page: 64 s, 95 s, 134 s, 196 s on the first four,
and a denser page can take much longer. Image requests are seconds once warm.
This is the dominant cost of the corpus, not prefill: 25 PDF pages are hours of
vision encoding on this host. The API matrix runs to completion in the
background; client spot checks use one file per modality.

### 2026-12-08 — the vision tower moves to Metal: 5.5x end-to-end

The tower's GEMMs and per-head attention now run through MetalPerformanceShaders
(`VisionMetal`), with the CPU implementation kept as the oracle and fallback
(`TINYTITAN_VISION_SCALAR=1` pins it). The GPU path uploads each weight once and
releases the Swift array, so it does not hold the 893 MB sidecar twice.

Same image (`media_test/photos/e428db98.jpg` (the apple fixture)), same server flags
(`--ram-budget 12G --max-context 32768 --reasoning off`), interleaved two rounds,
one request each, answer `Apples` in every run:

| Path | Round 1 | Round 2 | Vision encode |
| --- | ---: | ---: | ---: |
| CPU / Accelerate + scalar attention | 135.7 s | 135.0 s | ~118 s |
| Metal (MPS GEMM + softmax + attention) | 25.0 s | 24.3 s | ~7.3 s |

LLM prefill was ~17 s and decode ~0.33 s in both, so the change is the vision
path: **5.5x end-to-end, ~16x on the encode**.

Quality: `VisionAttentionParityTests` runs the same 27-block tower on both paths
against the real sidecar. Max |diff| 9.9e-06, mean 1.8e-07 over the 256-token
output (the CPU oracle's own float32 summation-order noise), and the corpus
answers are unchanged.

### 2026-12-08 — bounded decoding for arbitrary media sizes

The decode paths now bound work by the model's own budget instead of the
source file's:

- **Images** (`VisionImage.patches`): the source header gives the pixel size;
  the processor's `smart_resize` chooses the grid first, then the pixels are
  decoded at no more than **twice that target edge** via ImageIO thumbnailing
  (`CGImageSourceCreateThumbnailAtIndex`, no EXIF transform, matching PIL's
  `Image.open`). A 48 MP photo no longer allocates a full RGBA bitmap before
  the tower sees it; a source already within 2x keeps the exact previous path.
- **Video** (`VideoFrameSampler`): `AVAssetImageGenerator.maximumSize` is set
  from the per-frame share of `VideoPreprocessor.defaultMaxPixels`, with a 2x
  supersample and a 256...2048 px bound. A 4K clip is decoded at a few hundred
  pixels per frame, never at 3840x2160 per sampled frame.
- **PDF** (`PDFPageRenderer`): already bounded at 512 px on the long edge and
  32 pages; unchanged.

All of it is native (ImageIO, AVFoundation, CoreGraphics); **ffmpeg is not a
runtime dependency** and no media is staged outside the process's temp dir.

### 2026-12-08 — result (commit ee4fb98)

The corpus ran to completion on the Metal build: all 75 files decoded and
answered. 62 named the exact file stem or a listed synonym; the rest named
another prominent element of the same scene (`Street` for `car.jpg`, `Robin`
for `bird.jpg`) or an action (`Typing`, `Pouring`) — model answers, not media
failures. `tree.mp4` initially failed AVFoundation and now answers through the
ffmpeg fallback. `api-feature-check --media --video --pdf` is 13/13 after the
media refactor.

Client evidence on the same image: **pi passes** (`Apples`); **Cline's 400 is
fixed** (media a template leaves unmarked is appended and read); **Qwen Code
stalls a single-sequence server** because it opens a streaming request and a
second non-streaming one concurrently — the client shape is recorded on the
wiki as a known gap. The remaining clients ship tested-config recipes but were
not all exercised end-to-end in this pass.

## Client matrix (the 12 terminal agents on this Mac, 2026-12-07)

| # | Client | Binary | Version | Attachment path |
| --- | --- | --- | --- | --- |
| 1 | OpenCode | `opencode` | 2.4.5 | `run --file` |
| 2 | Claude Code | `claude` | 2.1.337 | stream-json image/document blocks |
| 3 | Codex CLI | `codex` | 0.174.0 | `exec -i` (images) |
| 4 | Pi | `pi` | 1.8.0 | `@file` (images) |
| 5 | Qwen Code | `qwen` | 0.19.2 | `@file` + OpenAI endpoint |
| 6 | Cline CLI | `cline` | 3.0.76 | prompt mention / read tool |
| 7 | Goose | `goose` | 1.62.0 | read tool |
| 8 | Aider | `aider` | 0.86.2 | positional file |
| 9 | Codewhale | `codewhale` | 0.10.4 | prompt mention / read tool |
| 10 | Continue CLI | `cn` | 1.5.47 | `@file` |
| 11 | Crush | `crush` | 0.105.0 | prompt mention |
| 12 | OpenHands | `openhands` | SDK 1.21.0 | read tool |

The corpus is `media_test/`: 25 subjects, each a JPEG (420–960 px), a one-page
PDF and a ~5 s H.264 clip, named by CRC32 so a file name cannot leak the
answer. The harness is `benchmark/media_client_matrix.py`; it checks the
model's answer against the subject `media_test/manifest.json` records for that
fixture and records `PASS`/`FAIL` per row.

## Evidence log

### 2026-12-07 — the reported shape, and a false alarm

`GET /v1/models` advertised no capabilities (id/object/owned_by only), which is
enough for a client to treat the route as text-only. That is the reported #37
shape, and the server-side request path itself passes 13/13 with image, video
and PDF.

While reproducing with pi 1.8.0, a 1.6k-token system prompt appeared to hang at
`--max-context 262144`, and the stall disappeared with `--prompt-cache-mode off`,
`TINYTITAN_CHECKPOINT_GRID_ONLY=1`, or `--max-context 32768`. A stack sample
showed `MTLCommandBuffer waitUntilCompleted` on the layer router. A gate on
interior checkpoint capture was prototyped, then **retracted**: on a quiet
machine the same prompt completes in 102 s and stores its checkpoint, and the
gate never fired because the KV is not host-streamed at 12G/256K. The stalls
coincided with a second heavy `swift build --build-tests` in another checkout on
this 24 GB Mac. The honest record is resource contention, not a deadlock, and no
code change was kept for it. The matrix is run on a quiet machine for the same
reason.

