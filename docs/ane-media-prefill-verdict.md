# ANE for media prefill — investigation verdict

Status: investigated 2026-12-08, **not enabled**. Verdict: the Neural Engine can
technically run the LLM's full-attention prefill after image/video rows are
injected, but it cannot serve the media workload as shipped, and the one
measured configuration failed the quality gate. The speed lever for media is the
vision tower, which now runs on Metal (`VisionMetal`), not the ANE.

## What the ANE path does

`RealForwardRunner+ANE.swift` runs one **full-attention layer's** prefill on the
ANE through a Core ML sidecar, then rebinds the command buffer so KV
quantization, the residual and the MoE continue on the GPU. It consumes the
layer's **normalised hidden state** (`scratch.normed`), not token ids.

Media rows are injected one step earlier: `RealForwardRunner+PrefillLayer.swift`
replaces the embedding lookup with `encodeMediaEmbeddingRows` for the image/video
positions before the layers run. So there is **no mechanical incompatibility**:
an ANE-accelerated full-attention layer sees the same rows an image or video
produced. GDN (linear-attention) layers and the MoE were never on the ANE.

## Why it is still not usable for media

1. **No shipped install carries a sidecar.** `models/qwen4-35b-a3b_4E16R`
   contains no `.mlpackage`/`.mlmodelc` and its manifest flags are
   `{aneSharedExpert: false, streamingPresent: true, turboQuantKV: false}`.
   The operator export (`tools/export_ane_prefill.py`) is a separate ~540 MB
   job; without it `anePrefill` is nil and the runner uses the GPU path.
2. **The measured Qwen 4 sidecar failed the quality gate.** It was 1.28x faster
   on a 6K prompt but its greedy output was not identical, so it is kept as
   `ane_prefill-rejected` (v7.6 release notes; `docs/handover-vision-media.md`
   item 6). Ornith was rejected under TT-099; both Inkling installs measured
   slower. A speed win that changes tokens is not a win under this repository's
   rule.
3. **Eligibility excludes the typical media prompt anyway.**
   `ANEPrefillAttention.eligibleChunk` serves only a full chunk
   (`tokenCount == chunkTokens`) or a continuation (`startPosition > 0`), at a
   history the sidecar enumerates (`h0/h4096/h8192/h12288`), with
   `startPosition % chunkTokens == 0`. A single image is ~250-900 tokens: one
   partial first chunk, which is explicitly left on the GPU because padding it
   to 4,096 costs more than the GPU path. Multi-page PDFs or many images can
   cross 4k and become eligible; a single photo or PDF page never does.
4. **It is disabled at the context that media uses.** The eligibility guard
   requires `kv?.streamsKVFromHost != true`; at `--max-context 262144` the KV is
   host-streamed, so ANE prefill is off for every 256K request.
5. **The expensive media phases are not ANE work.** Image decode/resize
   (ImageIO), PDF rasterisation (CoreGraphics) and video frame extraction
   (AVFoundation) are CPU/GPU code paths with no ANE kernel in this tree.

## What actually moved the needle

The vision tower was the bottleneck: 27 blocks of fp32 GEMMs and scalar
attention on the CPU, ~118 s for one 960 px JPEG. `VisionMetal` now runs the
GEMMs, softmax and per-head attention through MetalPerformanceShaders with the
CPU implementation kept as the oracle:

| Same image, same flags | Wall | Vision encode |
| --- | ---: | ---: |
| CPU / Accelerate + scalar attention | 135.5 s | ~118 s |
| Metal (MPS) | 24.6 s | ~7.3 s |

Quality: max \|diff\| 9.9e-06, mean 1.8e-07 against the CPU oracle; the answer is
identical. That is **5.5x end-to-end, ~16x on the encode**, without a quality
trade.

## If ANE is pursued later

The credible target is a **Core ML export of the vision tower (ViT)**, not the
LLM prefill: the ViT is a straight 27-block transformer with fixed shapes and no
KV cache, which is ANE-friendly. It would need:

- a converter from the tower's `vision_weights.safetensors` to a `.mlpackage`
  (none exists today; `tools/export_ane_prefill.py` exports LLM layers);
- an fp16 numerical check against `VisionAttentionParityTests`' fp32 oracle and
  the corpus answers before it could ship;
- a measured paired A/B against the Metal path, which is now the baseline.

Until then, `--prefill-ane` stays off for media, no sidecar is shipped, and the
Metal tower is the supported fast path.
