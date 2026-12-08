# Codewhale

```bash
codewhale --provider openai --model qwen4-35b-a3b_4E16R \
  --base-url http://127.0.0.1:8080/v1 --api-key tinytitan \
  exec --auto "@photo.jpg What is the main subject? Answer in one word."
```

`exec` is the non-interactive path; `--auto` enables its tools for the run.
