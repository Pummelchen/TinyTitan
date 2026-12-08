# TinyTitan 7.6.3 LTS

Released 2026-12-08. A correction to 7.6.2: the vision-sidecar extraction now
also runs on both **Inkling 2 Mini** installs. Everything 7.6.2 changed is
unchanged; this release makes its all-family claim true.

## Highlights

- **Both Inkling installs extract their vision sidecar.** The direct `repack`
  rows deliberately leave the installer's Python interpreter unset (the repacker
  is Swift-only), and the sidecar step used that variable unconditionally, so
  Inkling printed the "installed without the vision sidecar" warning instead of
  extracting. `install_vision_sidecar` now resolves the interpreter itself when
  the caller has none, and still names the retry command when no usable Python
  exists. Qwen 4 and Ornith were unaffected because their converter branches
  resolve Python already.
- **7.6.2 remains the release for the capability listing, the request-body
  ceiling, the Metal vision tower and bounded image/PDF/video decoding.** This
  patch changes only the Inkling install path.

## Verification

- The helper was driven directly on the repack path with `python` unset: it
  resolved an interpreter, created the sidecar, and a second call was a no-op;
  with no usable Python it printed the warning and the exact retry command
  instead of failing the install.
- The three sidecars were extracted against their pins and are tensor-identical
  to the qualified ones: Qwen 4 333/333, Ornith 333/333, Inkling 422/422.
- `tools/lint.sh`: 19/19, including the shell and shellcheck gates.
- **CI:** the tagged commit's run was cancelled in the queue by GitHub's
  hosted-runner capacity (https://github.com/Pummelchen/TinyTitan/actions/runs/48111840973); `aba5a63` was cancelled the same way. The
  installer fix is verified by the local gates and the direct helper/sidecar
  tests below; the last full green CI was `b4c8204` at 12:53Z
  (https://github.com/Pummelchen/TinyTitan/actions/runs/48058463993). Published
  over the cancelled run with `TINYTITAN_RELEASE_ALLOW_RED_CI`, as
  `docs/release-process.md` requires.
- **Not checked (no input):** `ornith-4`, `inkling2-gguf-q4` and
  `inkling2-nvfp4` are not installed on this machine; their golden baselines and
  live media runs are reported not checked, not re-measured. No model was
  fetched for a row.

## Checksum

`tinytitan-7.6.3-macos-arm64.tar.gz` sha256: `SHA256_PENDING`
`tinytitan-7.6.3-macos-arm64.tar.gz` size: `ARCHIVE_BYTES_PENDING` bytes
`tinytitan-lib-7.6.3-macos-arm64.tar.gz` sha256: `LIBRARY_SHA256_PENDING`
`tinytitan-lib-7.6.3-macos-arm64.tar.gz` size: `LIBRARY_BYTES_PENDING` bytes
`tinytitan-7.6.3-tools.tar.gz` sha256: `TOOLS_SHA256_PENDING`
`tinytitan-7.6.3-tools.tar.gz` size: `TOOLS_BYTES_PENDING` bytes
