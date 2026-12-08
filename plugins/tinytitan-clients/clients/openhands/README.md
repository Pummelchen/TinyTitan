# OpenHands

OpenHands is a Python agent, not a thin model client: it runs tools against the
workspace. Point its LLM at the loopback server:

```bash
export LLM_MODEL=openai/qwen4-35b-a3b_4E16R
export LLM_BASE_URL=http://127.0.0.1:8080/v1
export LLM_API_KEY=tinytitan
export OPENHANDS_SUPPRESS_BANNER=1
openhands --headless --json -t \
  "What is the main subject of /abs/path/photo.jpg? Answer in one word."
```

OpenHands reads the file through its tools; whether the image itself reaches the
model depends on the tool's return shape.
