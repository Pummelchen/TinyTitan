# TinyTitan 7.6.2 LTS

Released 2026-12-08. A patch for fresh installs: every shipped family's vision
tower is now part of the install, and a missing one is reported with the exact
command instead of silently serving text-only (#38).

## Highlights

- **Every fresh install includes its vision tower (#38).** The text converters
  deliberately drop `model.visual.*` and delete each source shard as they
  convert, so each tower was a separate manual extraction and a fresh install had
  no `<install>/vision/`. `tools/install_models.sh` now runs
  `tools/extract_qwen4_vision.py` with the family's pinned repository and
  revision as the final step: **Qwen 4** (333 tensors), **Ornith 1.5** (333) and
  both **Inkling 2 Mini** installs (422). That is a 0.6-1 GB range fetch, never a
  second model download, and a failure prints the retry command instead of
  failing the 16-114 GB install that already succeeded.
- **A missing sidecar is no longer silent.** The load path logs the install path
  and the extract command, so an operator sees why a route is text-only. The
  capability listing keeps telling the truth (`vision: false`,
  `input_modalities: ["text"]`) rather than claiming media it cannot serve.

## Verification

- Reproduced the report by hiding `models/qwen4-35b-a3b_4E16R/vision`: the listing
  became `input_modalities: ["text"]`, `vision: false`, and the new warning named
  the directory it expected.
- Ran the extractor into scratch directories for all three families against
  their pinned revisions: Qwen 4 333/333, Ornith 333/333 and Inkling 422/422
  tensors byte-identical to the qualified sidecars (only the safetensors header
  ordering differs).
- `tools/lint.sh`: 19/19; the shell and shellcheck gates are green; CI on the
  tagged commit (compile/test) is the release gate.
- CI on the tagged commit (compile/test) is the release gate.
- **CI:** the tagged commit's run was cancelled without a runner by GitHub's
  hosted-runner capacity (https://github.com/Pummelchen/TinyTitan/actions/runs/48096547282): three jobs never left the queue and one got a
  runner and passed. The substantive commit `b4c8204` passed the full CI at
  12:53Z (https://github.com/Pummelchen/TinyTitan/actions/runs/48058463993), and
  the local gates in this release re-ran the same checks. Published over that
  cancelled run with `TINYTITAN_RELEASE_ALLOW_RED_CI`, as
  `docs/release-process.md` requires.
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
