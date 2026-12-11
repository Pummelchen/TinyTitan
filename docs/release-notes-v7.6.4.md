# TinyTitan 7.6.4 LTS

Released 2026-12-11. The media shapes the twelve terminal clients actually send
are accepted, and a PDF page renders at 1024 px by default, so small print is
read instead of invented.

## Highlights

- **PDF pages render at 1024 px on the long edge by default** (was 512). Measured
  on a fixture whose only answer was 6-point text: at 512 the model answered
  `88472913` — a value that appears nowhere in the document — for a page that
  says `WALRUS-7`; at 1024 it answered `WALRUS-7`. That is a correctness defect,
  not a style preference. The cost is recorded rather than hidden: 206 -> 766
  prompt tokens and 411 s -> 1321 s for that page. `TINYTITAN_PDF_PAGE_EDGE`
  (512...2048) keeps the cheap raster reachable and 1536 serves dense small
  print; `docs/server-api.md` documents the tradeoff with the measurement.
- **A PDF sent as an `image_url` part is rendered.** Aider has no `file` part
  path: with `supports_pdf_input` set it sends a document as
  `{"type":"image_url","image_url":{"url":"data:application/pdf;..."}}`, which is
  what litellm does for every provider that takes PDFs. The validator accepted
  documents only in a `file`/`input_file` part and refused this as a bad image,
  so Aider answered "No document came through in your message" and its PDF rows
  could only pass by reading the filename.
- **The nested `file` part is accepted.** OpenCode attaches a PDF as OpenAI's
  Chat shape, `{"type":"file","file":{"file_data":...}}`; only the top-level
  Responses shape was read, so every OpenCode document failed with "file content
  part has no file_data" while its images passed. The part now decodes both
  shapes and routes by the data URL's MIME — PDF pages, image or video — so a
  mislabelled payload is refused rather than misread.
- **GIF images are accepted.** The whitelist was PNG, JPEG and WebP, so a GIF
  turn was refused with `unsupported image media type image/gif`; Claude Code
  documents GIF as an input it forwards and the decoder reads it.
- **An unknown tool name no longer aborts the turn.** Goose's `apple.pdf`
  returned a 500 `unknown_tool`, because the parser threw when a generated name
  fell outside the request's tool list. That list constrains the guided grammar,
  not the client's policy: the call is surfaced now and the client decides.
- **The corpus is named by CRC32.** The matrix put the fixture path in every
  client's prompt, so a name like `apple.jpg` answered the question by itself —
  measured against the API with no attachment at all. All 75 fixtures are
  `<crc32>.<ext>` and `media_test/manifest.json` is the only place the subject
  lives.
- **The client matrix drives all twelve clients, and can no longer report a run
  it never made.** A run with no fixture refuses at 2 and writes nothing instead
  of exiting 0 over an empty table; a resumed run that measures nothing leaves
  the record alone; a client-state directory left in the corpus is named and
  skipped instead of crashing the API adapter; and rows are measured with
  thinking off, because the model's card default spent a 32-token budget on
  reasoning and returned an empty answer.

## Verification

- `tools/lint.sh`: 19/19.
- `swift test --no-parallel`: passed.
- `tools/golden-baseline.sh --check qwen4`: ok, output identical to baseline.
- **CI:** `tools/release.sh --publish` refuses without a green compile/test run
  on this commit (`tools/ci-green.sh`).
- **Not checked (no input):** `ornith-4`, `inkling2-gguf-q4` and
  `inkling2-nvfp4` are not installed on this machine; their golden baselines are
  reported not checked, not re-measured. No model was fetched for a row.
- The live client rows behind the claims above were measured against the Qwen 4
  install when those commits landed; nothing was re-measured for these notes.

## Checksum

`tinytitan-7.6.4-macos-arm64.tar.gz` sha256: `SHA256_PENDING`
`tinytitan-7.6.4-macos-arm64.tar.gz` size: `ARCHIVE_BYTES_PENDING` bytes
`tinytitan-lib-7.6.4-macos-arm64.tar.gz` sha256: `LIBRARY_SHA256_PENDING`
`tinytitan-lib-7.6.4-macos-arm64.tar.gz` size: `LIBRARY_BYTES_PENDING` bytes
`tinytitan-7.6.4-tools.tar.gz` sha256: `TOOLS_SHA256_PENDING`
`tinytitan-7.6.4-tools.tar.gz` size: `TOOLS_BYTES_PENDING` bytes
