# Cline CLI

```bash
cline auth -p openai -k tinytitan -b http://127.0.0.1:8080/v1 \
  -m qwen4-35b-a3b_4E16R

cline "What is the main subject? Answer in one word. @/abs/path/photo.jpg" \
  -P openai-compatible -m qwen4-35b-a3b_4E16R --json -y
```

The first command writes `~/.cline/data/settings/providers.json`; the second
runs headless. `-y` approves the read tool for the run.
