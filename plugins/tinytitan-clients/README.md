# TinyTitan client configurations

Copy-paste configurations that point twelve terminal coding agents at the
loopback server. Every provider here is OpenAI- or Anthropic-compatible; the
model id is whatever `curl -s http://127.0.0.1:8080/v1/models` reports (the
examples use `qwen4-35b-a3b_4E16R`).

Start the server first:

```bash
.build/release/TinyTitanServer --model models/qwen4-35b-a3b_4E16R \
  --ram-budget 12G --max-context 262144 --max-request-mib 64 --reasoning off
```

`--max-request-mib` matters for media: a client sends the image as base64
beside its own prompt and tool definitions, and the old 1 MiB ceiling refused
a real Codex image turn with 413 before the model saw it.

| Client | Config file | Media path |
| --- | --- | --- |
| OpenCode | `plugins/opencode-tinytitan/opencode.json` | `run --file` |
| Claude Code | `clients/claude/env.sh` | stream-json `image`/`document` |
| Codex CLI | `clients/codex/config.toml` | `exec -i` |
| Pi | `clients/pi/models.json` | `@file` |
| Qwen Code | command flags | `@file` in the prompt |
| Cline | `clients/cline/README.md` | `cline auth`, then `@file` |
| Continue CLI | `clients/continue/config.yaml` | `@file` |
| Crush | `clients/crush/crush.json` | mention in the prompt |
| Goose | `clients/goose/config.yaml` | read tool |
| Aider | `clients/aider/README.md` | positional file |
| Codewhale | `clients/codewhale/README.md` | mention in the prompt |
| OpenHands | `clients/openhands/README.md` | read tool |

The measured client × media matrix is in
`benchmark/media_client_matrix.py` and the wiki's Multimodal Input page. A
client whose own prompt is 10k tokens costs about twelve minutes of prefill on
a 24 GB M3; that is a property of the client's prompt, not of the media.
