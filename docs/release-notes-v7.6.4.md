# TinyTitan 7.6.4 LTS

Tag `v7.6.4`, 2026-12-10. The media shapes the twelve terminal clients actually
send are accepted, and a PDF page renders at 1024 px by default, so small print
is read instead of invented.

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
  lives; the harness reads it for grading and for `--subjects`.
- **The client matrix drives all twelve clients.** Video rows are recorded
  `unsupported`, because no terminal client attaches a clip, so the API corpus
  stays the only video surface. Per-client fixes found by running them: Qwen
  needs `--bare --approval-mode yolo`; Codex needs `apps` disabled, or 1.2 MB of
  connector schemas pads every prompt past the context; Cline is pinned to
  `--thinking none --compaction off`; aider's flag is `--yes-always`; crush needs
  its provider named; Continue takes a plain path; Codewhale's prompt names the
  absolute path, because an `@mention` is rebased into its workspace and the read
  fails there; OpenHands needs `--override-with-envs` to start headless.

## Verification

At the tag:

- `tools/lint.sh`: 19/19, the docs gate included.
- `PDFMediaTests`: 13/13, model-free — the 1024 default, the `image_url` PDF, the
  nested `file` part for PDF, image and video, the refused unknown media type,
  and GIF.
- The live rows quoted above (Aider's PDF row, OpenCode 6/6, Goose 6/6) were
  measured against the Qwen 4 install when those commits landed; nothing was
  re-measured for these notes.
- **CI:** on the tagged commit the `test`, `library-demo` and `supply-chain` jobs
  were cancelled; `thread-sanitizer` completed and passed
  (https://github.com/Pummelchen/TinyTitan/actions/runs/48622704984). The last
  full green CI on `main` is `b4c82040`, 2026-12-08 12:19Z
  (https://github.com/Pummelchen/TinyTitan/actions/runs/48058463993). Publishing
  over it would need `TINYTITAN_RELEASE_ALLOW_RED_CI` with a reason, as
  `docs/release-process.md` requires.
- **Not checked (no input):** `ornith-4`, `inkling2-gguf-q4` and
  `inkling2-nvfp4` are not installed on this machine; their golden baselines and
  live media runs are reported not checked, not re-measured. No model was
  fetched for a row.

After the tag, on `main` (not part of v7.6.4):

- `tools/lint.sh`: 19/19 again, measured 2026-12-11.
- `PDFMediaTests`: 14/14 — `TINYTITAN_PDF_PAGE_EDGE` is now pinned through the
  validator, which is the path an operator's environment actually reaches, with
  its fallback for a value outside 512...2048.
- `benchmark/test_media_client_matrix.py`: 10/10 — a matrix run with no fixture
  refuses at 2 and writes nothing, instead of exiting 0 over an empty table.

## Checksum

`tinytitan-7.6.4-macos-arm64.tar.gz` sha256: `SHA256_PENDING`
`tinytitan-7.6.4-macos-arm64.tar.gz` size: `ARCHIVE_BYTES_PENDING` bytes
`tinytitan-lib-7.6.4-macos-arm64.tar.gz` sha256: `LIBRARY_SHA256_PENDING`
`tinytitan-lib-7.6.4-macos-arm64.tar.gz` size: `LIBRARY_BYTES_PENDING` bytes
`tinytitan-7.6.4-tools.tar.gz` sha256: `TOOLS_SHA256_PENDING`
`tinytitan-7.6.4-tools.tar.gz` size: `TOOLS_BYTES_PENDING` bytes
