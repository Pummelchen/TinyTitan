# Qwen Code

Point it at the loopback server with the OpenAI-compatible flags:

```bash
qwen -p "@photo.jpg What is the main subject? Answer in one word." \
  --auth-type openai \
  --openai-base-url http://127.0.0.1:8080/v1 \
  --openai-api-key tinytitan \
  -m qwen4-35b-a3b_4E16R
```

`@file` is resolved by the client; use an absolute path when the working
directory is not the file's directory. Image support depends on the client
release; `package.json` and the matrix result are the evidence, not this note.
