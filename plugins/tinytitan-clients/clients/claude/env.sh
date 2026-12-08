# Claude Code speaks the Anthropic /v1/messages surface TinyTitan serves.
export ANTHROPIC_BASE_URL="http://127.0.0.1:8080"
export ANTHROPIC_AUTH_TOKEN="tinytitan"
export ANTHROPIC_API_KEY="tinytitan"
# Claude Code does not know this id; the warning is harmless, and the server
# reports the real window in GET /v1/models.
exec claude --model qwen4-35b-a3b_4E16R "$@"
