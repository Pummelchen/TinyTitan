# Aider

```bash
OPENAI_API_KEY=tinytitan aider \
  --openai-api-base http://127.0.0.1:8080/v1 \
  --model openai/qwen4-35b-a3b_4E16R \
  --message "What is the main subject? Answer in one word." \
  --no-auto-commits --yes /abs/path/photo.jpg
```

Aider passes a positional file to the model as context. A vision-capable model
sees an image file; a text model receives its path.
