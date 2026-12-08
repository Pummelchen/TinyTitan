# TinyTitan 7.6.2 LTS

Released 2026-12-08. A patch for fresh Qwen 4 installs: the vision sidecar is now
part of the install, and a missing one is reported with the exact command instead
of silently serving text-only (#38).

## Highlights

- **Fresh Qwen 4 installs include the vision tower (#38).** The text converter
  deliberately drops `model.visual.*` and deletes each source shard as it
  converts, so the 333-tensor tower was a separate manual extraction and a fresh
  install had no `<install>/vision/`. `tools/install_models.sh` now runs
  `tools/extract_qwen4_vision.py --output <install>/vision` as the final Qwen 4
  step — a ~1 GB range fetch from the pinned revision, with the 114 GB model
  download not repeated — and prints the retry command if it cannot complete.
- **A missing sidecar is no longer silent.** The load path logs the install path
  and the extract command, so an operator sees why a route is text-only. The
  capability listing keeps telling the truth (`vision: false`,
  `input_modalities: ["text"]`) rather than claiming media it cannot serve.

## Verification

- Reproduced the report by hiding `models/qwen4-35b-a3b_4E16R/vision`: the listing
  became `input_modalities: ["text"]`, `vision: false`, and the new warning named
  the directory it expected.
- Ran the extractor into a scratch directory: 333 tensors, 0.89 GB, and every
  tensor byte-identical to the qualified sidecar (only the safetensors header
  ordering differs).
- `tools/lint.sh`: 19/19; the shell and shellcheck gates are green; CI on the
  tagged commit (compile/test) is the release gate.
- **CI:** the tagged commit's run was cancelled by the runner infrastructure
  (https://github.com/Pummelchen/TinyTitan/actions/runs/48079218902) after 15
  minutes, on every attempt; the same CI passed on the substantive commit
  `b4c8204` (https://github.com/Pummelchen/TinyTitan/actions/runs/48058463993).
  This release is published over that cancelled run with
  `TINYTITAN_RELEASE_ALLOW_RED_CI`, as `docs/release-process.md` allows; the
  local gates in this run are the same ones.
- **Not checked (no input):** `ornith-4`, `inkling2-gguf-q4` and
  `inkling2-nvfp4` are not installed on this machine, so their golden baselines
  are reported not checked, not re-measured. No model was fetched for a row.

## Checksum

`tinytitan-7.6.2-macos-arm64.tar.gz` sha256: `SHA256_PENDING`
`tinytitan-7.6.2-macos-arm64.tar.gz` size: `ARCHIVE_BYTES_PENDING` bytes
`tinytitan-lib-7.6.2-macos-arm64.tar.gz` sha256: `LIBRARY_SHA256_PENDING`
`tinytitan-lib-7.6.2-macos-arm64.tar.gz` size: `LIBRARY_BYTES_PENDING` bytes
`tinytitan-7.6.2-tools.tar.gz` sha256: `TOOLS_SHA256_PENDING`
`tinytitan-7.6.2-tools.tar.gz` size: `TOOLS_BYTES_PENDING` bytes
