#!/usr/bin/env python3
"""Client x media matrix for TT-151: attach a fixture through each terminal
agent and check the answer against the subject `media_test/manifest.json`
records for that fixture.

This is a benchmark harness, not a gate: it drives real clients against a
TinyTitan server the operator already started (it never starts, stops or
installs a model) and records one row per (client, file, outcome).

Usage:
  benchmark/media_client_matrix.py --client opencode --file media_test/photos/cat.jpg
  benchmark/media_client_matrix.py --clients opencode,pi,codex --formats photos --limit 3
  benchmark/media_client_matrix.py --clients all --formats photos,pdf --out .build/media-matrix
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import urllib.request
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
SERVER = os.environ.get("TINYTITAN_URL", "http://127.0.0.1:8080")
MODEL = "qwen4-35b-a3b_4E16R"

# The model answers a synonym as often as the file stem ("Plane" for
# airplane.jpg); the row is about whether the picture was read, not about
# matching one spelling.
ALIASES = {
    "airplane": ["airplane", "plane", "jet", "aircraft"],
    "bicycle": ["bicycle", "bike", "cycle"],
    "boat": ["boat", "ship", "sailboat"],
    "bus": ["bus", "coach"],
    "car": ["car", "automobile", "vehicle"],
    "computer": ["computer", "laptop", "pc", "desktop"],
    "cow": ["cow", "cattle", "ox"],
    "flower": ["flower", "blossom", "rose"],
    "house": ["house", "home", "building"],
    "man": ["man", "person", "male"],
    "phone": ["phone", "telephone", "smartphone", "cellphone"],
    "river": ["river", "stream", "water"],
    "train": ["train", "railway", "locomotive"],
    "tree": ["tree", "forest"],
    "woman": ["woman", "person", "female"],
}


def client_supports(client: str, media_format: str) -> bool:
    """Whether this client has an attachment path for the format at all.

    Video is an API surface in this release: none of the twelve terminal
    agents accepts a video attachment, so a client x video row is recorded as
    unsupported rather than as a failed model run. The API adapter still
    exercises every video.
    """
    if client == "api":
        return True
    if media_format == "videos":
        # No terminal client actually attaches a clip; OpenCode drops it before
        # sending. Video remains an API surface.
        return False
    return True


def matches(subject: str, answer: str) -> bool:
    text = answer.lower()
    return any(word in text for word in ALIASES.get(subject, [subject]))


PROMPTS = {
    "photos": "What is the main subject of this image? Answer with one word.",
    "pdf": "What is the subject of this document? Answer with one word.",
    "videos": "What is shown in this video? Answer with one word.",
}


def corpus_subject(path: pathlib.Path) -> str:
    """The subject a renamed fixture holds, from `media_test/manifest.json`.

    Fixtures are named by CRC32 so the name cannot leak the answer; the
    manifest is the only place the mapping lives.
    """
    manifest = pathlib.Path("media_test/manifest.json")
    if manifest.exists():
        table = json.loads(manifest.read_text(encoding="utf-8"))
        return table.get(f"{path.parent.name}/{path.name}", path.stem)
    return path.stem


MIMES = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
    ".pdf": "application/pdf",
    ".mp4": "video/mp4",
}


def media_kind(path: pathlib.Path) -> str:
    suffix = path.suffix.lower()
    if suffix in (".jpg", ".jpeg", ".png", ".webp"):
        return "photos"
    if suffix == ".pdf":
        return "pdf"
    return "videos"


def b64(path: pathlib.Path) -> str:
    return base64.b64encode(path.read_bytes()).decode()


def mime(path: pathlib.Path) -> str:
    return MIMES[path.suffix.lower()]


RUN_CWD = pathlib.Path(".build/media-run").resolve()


def run(
    cmd: list[str], env: dict[str, str] | None = None, stdin: str | None = None, timeout: int = 600
) -> tuple[int, str]:
    merged = os.environ.copy()
    merged.update(env or {})
    try:
        proc = subprocess.run(
            cmd,
            cwd=RUN_CWD,
            env=merged,
            input=stdin,
            text=True,
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=timeout,
        )
        return proc.returncode, proc.stdout
    except subprocess.TimeoutExpired as exc:
        out = exc.stdout or ""
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        return 124, out + f"\n[timeout after {timeout}s]"
    except FileNotFoundError as exc:
        return 127, f"[missing binary: {exc}]"


def claude_blocks(path: pathlib.Path, prompt: str) -> list[dict]:
    block = {
        "type": "image" if path.suffix.lower() != ".pdf" else "document",
        "source": {"type": "base64", "media_type": mime(path), "data": b64(path)},
    }
    return [{"type": "text", "text": prompt}, block]


def api_call(path: pathlib.Path, prompt: str, timeout: int) -> tuple[int, str]:
    """The server-side half of the matrix: the same media through the API with
    no client prompt overhead, which is what makes 25x3 files affordable."""
    data = f"data:{mime(path)};base64,{b64(path)}"
    if media_kind(path) == "photos":
        part = {"type": "image_url", "image_url": {"url": data}}
    elif media_kind(path) == "pdf":
        part = {"type": "file", "file_data": data}
    else:
        part = {"type": "video_url", "video_url": {"url": data}}
    body = {
        "model": MODEL,
        "messages": [{"role": "user", "content": [{"type": "text", "text": prompt}, part]}],
        "max_tokens": 32,
        "temperature": 0,
        # The model's card default is thinking on, and the reasoning spends the
        # whole 32-token budget: measured on a corpus PDF, finish=length with an
        # empty content and the answer only in reasoning_content. Thinking off
        # answers the same page in 3 tokens.
        "reasoning_effort": "off",
    }
    req = urllib.request.Request(
        SERVER + "/v1/chat/completions",
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json"},
    )
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(req, timeout=timeout) as response:
            payload = json.load(response)
        text = payload["choices"][0]["message"].get("content") or ""
        return 0, text
    except Exception as exc:  # the row records the failure text
        return 1, f"{type(exc).__name__}: {exc}"


def adapter(client: str, path: pathlib.Path, prompt: str) -> tuple[list[str], dict, str | None]:
    if client == "opencode":
        # `#off` is the provider file's thinking-off variant. The bare model id
        # leaves the server on its card default, and the reasoning then costs
        # minutes per row.
        return (
            [
                "opencode",
                "run",
                "--model",
                f"tinytitan/{MODEL}#off",
                "--file",
                str(path),
                prompt,
            ],
            {},
            None,
        )
    if client == "claude":
        payload = {
            "type": "user",
            "message": {"role": "user", "content": claude_blocks(path, prompt)},
        }
        return (
            [
                "claude",
                "-p",
                "--model",
                MODEL,
                "--input-format",
                "stream-json",
                "--output-format",
                "stream-json",
                "--verbose",
                "--system-prompt",
                "Answer with one word.",
            ],
            {
                "ANTHROPIC_BASE_URL": SERVER,
                "ANTHROPIC_AUTH_TOKEN": "tinytitan",
                "ANTHROPIC_API_KEY": "tinytitan",
            },
            json.dumps(payload) + "\n",
        )
    if client == "codex":
        return (
            [
                "codex",
                "exec",
                "--skip-git-repo-check",
                "-m",
                MODEL,
                "-c",
                "project_doc_max_bytes=0",
                "--disable",
                "apps",
                "-c",
                'model_reasoning_effort="none"',
                prompt,
                "-i",
                str(path),
            ],
            {"TINYTITAN_API_KEY": "tinytitan"},
            None,
        )
    if client == "pi":
        return (
            [
                "pi",
                "-p",
                "--no-session",
                "--no-tools",
                "--no-context-files",
                "--thinking",
                "off",
                "--system-prompt",
                "Answer with one word.",
                "--model",
                f"tinytitan/{MODEL}",
                f"@{path}",
                prompt,
            ],
            {},
            None,
        )
    if client == "qwen":
        return (
            [
                "qwen",
                "-p",
                "--bare",
                "--approval-mode",
                "yolo",
                f"@{path} {prompt}",
                "--auth-type",
                "openai",
                "--openai-base-url",
                SERVER + "/v1",
                "--openai-api-key",
                "tinytitan",
                "-m",
                MODEL,
            ],
            {},
            None,
        )
    if client == "cline":
        return (
            [
                "cline",
                f"{prompt} @{path}",
                "-P",
                "openai-compatible",
                "-m",
                MODEL,
                "--thinking",
                "none",
                "--compaction",
                "off",
                "--json",
                "-y",
            ],
            {},
            None,
        )
    if client == "goose":
        return (["goose", "run", "-t", f"{prompt} The file is {path}"], {}, None)
    if client == "aider":
        return (
            [
                "aider",
                "--message",
                prompt,
                "--model",
                f"openai/{MODEL}",
                "--openai-api-base",
                SERVER + "/v1",
                "--openai-api-key",
                "tinytitan",
                "--no-auto-commits",
                "--yes-always",
                str(path),
            ],
            {"OPENAI_API_KEY": "tinytitan"},
            None,
        )
    if client == "codewhale":
        return (
            [
                "codewhale",
                # An @mention is rebased into the workspace and its read fails
                # there; naming the absolute path in the prompt lets its
                # read/view tool open the real file.
                "--provider",
                "openai",
                "--model",
                MODEL,
                "--base-url",
                SERVER + "/v1",
                "--api-key",
                "tinytitan",
                "exec",
                "--auto",
                f"Read the file {path} and answer: {prompt}",
            ],
            {},
            None,
        )
    if client == "continue":
        return (
            [
                "cn",
                "-p",
                "--auto",
                "--config",
                str(pathlib.Path.home() / ".continue/config.yaml"),
                "--prompt",
                str(path),
                # This build rejects `-p` without a positional prompt, and
                # `--prompt` alone does not satisfy it.
                prompt,
            ],
            {},
            None,
        )
    if client == "crush":
        return (
            [
                "crush",
                "run",
                "-m",
                f"tinytitan/{MODEL}",
                "-y",
                "--quiet",
                f"@{path} {prompt}",
            ],
            {},
            None,
        )
    if client == "openhands":
        env = {
            "LLM_MODEL": f"openai/{MODEL}",
            "LLM_BASE_URL": SERVER + "/v1",
            "LLM_API_KEY": "tinytitan",
            "OPENHANDS_SUPPRESS_BANNER": "1",
        }
        return (
            [
                "openhands",
                "--headless",
                "--json",
                # Without this the CLI refuses to start: it wants settings
                # configured, and the env block is the settings here.
                "--override-with-envs",
                "-t",
                f"{prompt} The file is at {path}",
            ],
            env,
            None,
        )
    raise SystemExit(f"unknown client {client}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    parser.add_argument("--clients", default="all")
    parser.add_argument("--formats", default="photos,pdf,videos")
    parser.add_argument("--subjects", default="")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--timeout", type=int, default=1800)
    parser.add_argument("--out", default=".build/media-matrix")
    parser.add_argument(
        "--controls",
        action="store_true",
        help="run one neutral-named fixture per client as a name-leak control",
    )
    parser.add_argument("--file", help="probe one file for one client and print the answer")
    parser.add_argument("--client", help="client for --file")
    options = parser.parse_args()

    clients = [
        "opencode",
        "claude",
        "codex",
        "pi",
        "qwen",
        "cline",
        "goose",
        "aider",
        "codewhale",
        "continue",
        "crush",
        "openhands",
    ]
    if options.clients != "all":
        clients = [c.strip() for c in options.clients.split(",") if c.strip()]

    if options.file:
        if not options.client:
            raise SystemExit("--file needs --client")
        path = pathlib.Path(options.file).resolve()
        if not path.is_file() or path.suffix.lower() not in MIMES:
            raise SystemExit(f"--file {options.file}: not a media fixture")
        prompt = PROMPTS[media_kind(path)]
        RUN_CWD.mkdir(parents=True, exist_ok=True)
        if options.client == "api":
            code, out = api_call(path, prompt, options.timeout)
            print(f"exit={code}\n{out}")
            return 0 if code == 0 else 1
        cmd, env, stdin = adapter(options.client, path, prompt)
        code, out = run(cmd, env, stdin, options.timeout)
        print(f"exit={code}\n{out}")
        return 0 if code == 0 else 1

    # A control answers the question about a file whose name says nothing, so a
    # pass can only come from the media. Without it a pass may just be the model
    # reading its own prompt: asked for the subject of ".../apple.jpg" with no
    # attachment at all, the model answers "Apple".
    controls = options.controls
    control_subject = {"photos": "apple", "pdf": "cat"}
    players = sorted(
        pathlib.Path("media_control").glob("*")
        if controls
        else pathlib.Path("media_test").glob("*/*")
    )
    # A client that ran here before leaves its own state next to the fixture
    # (codewhale writes .codewhale/), and the glob would count it as one.
    fixtures = []
    for path in players:
        if path.is_file() and path.suffix.lower() in MIMES:
            fixtures.append(path)
        else:
            print(f"skip {path}: not a media fixture", file=sys.stderr)
    players = fixtures
    if options.subjects and not controls:
        wanted = {s.strip() for s in options.subjects.split(",")}
        players = [p for p in players if corpus_subject(p) in wanted]
    formats = {f.strip() for f in options.formats.split(",")}
    if not controls:
        players = [p for p in players if p.parent.name in formats]
    if controls:
        players = [p for p in players if p.suffix.lower() in (".jpg", ".jpeg", ".pdf")]
    if options.limit:
        by_format: dict[str, int] = {}
        kept = []
        for p in players:
            n = by_format.get(p.parent.name, 0)
            if n < options.limit:
                kept.append(p)
                by_format[p.parent.name] = n + 1
        players = kept

    # A run with nothing to attach writes an empty results.jsonl and an empty
    # summary table, and exits 0 -- a green row over a measurement that never
    # happened, which is the one thing this harness exists to prevent.
    if not players:
        source = "media_control/" if controls else "media_test/*/*"
        if controls:
            filters = ["control suffixes .jpg/.jpeg/.pdf"]
        else:
            filters = [f"--formats {options.formats}"]
        if options.subjects and not controls:
            filters.append(f"--subjects {options.subjects}")
        if options.limit:
            filters.append(f"--limit {options.limit}")
        print(
            f"refusing to run: no fixture under {source} survives {', '.join(filters)}; "
            "nothing was written",
            file=sys.stderr,
        )
        return 2

    outdir = pathlib.Path(options.out)
    outdir.mkdir(parents=True, exist_ok=True)
    # The clients run in a scratch tree so an @mention is rebased there and
    # never into the repository; without it every client reports 127.
    RUN_CWD.mkdir(parents=True, exist_ok=True)
    done: set[tuple[str, str, str]] = set()
    for existing in outdir.glob("*.jsonl"):
        if existing.name == "results.jsonl":
            continue
        for line in existing.read_text().splitlines():
            try:
                row = json.loads(line)
                done.add((row["client"], row["format"], row["file"]))
            except (ValueError, KeyError):
                continue
    rows = []
    for client in clients:
        for path in players:
            path = path.resolve()
            kind = media_kind(path)
            prompt = PROMPTS[kind]
            fmt_name = "control" if controls else path.parent.name
            subject = control_subject.get(kind, "apple") if controls else corpus_subject(path)
            if (client, fmt_name, path.name) in done:
                print(f"skip {client} {fmt_name} {path.name} (already recorded)")
                continue
            started = time.time()
            if not client_supports(client, kind):
                row = {
                    "client": client,
                    "format": kind,
                    "file": path.name,
                    "subject": subject,
                    "exit": 0,
                    "pass": False,
                    "unsupported": True,
                    "answer": "client has no video attachment path; video is API-only",
                    "seconds": 0.0,
                }
                rows.append(row)
                print(f"SKIP {client:10s} {kind:6s} {path.name:15s} unsupported by client")
                (outdir / f"{client}-{kind}.jsonl").open("a").write(json.dumps(row) + "\n")
                continue
            if client == "api":
                code, out = api_call(path, prompt, options.timeout)
            else:
                cmd, env, stdin = adapter(client, path, prompt)
                code, out = run(cmd, env, stdin, options.timeout)
            answer = out.strip()[-400:]
            ok = matches(subject, out) and code == 0
            row = {
                "client": client,
                "format": fmt_name,
                "file": path.name,
                "subject": subject,
                "exit": code,
                "pass": ok,
                "seconds": round(time.time() - started, 1),
                "answer": answer,
            }
            rows.append(row)
            print(
                f"{'PASS' if ok else 'FAIL'} {client:10s} {path.parent.name:6s} "
                f"{path.name:15s} {row['seconds']:6.1f}s exit={code}"
            )
            (outdir / f"{client}-{path.parent.name}.jsonl").open("a").write(json.dumps(row) + "\n")

    # A resumed run that found every row already recorded would otherwise
    # overwrite results.jsonl and summary.md with a table of nothing.
    if not rows:
        print(
            f"refusing to write: every row was already recorded under {outdir}; "
            "the existing records were left alone",
            file=sys.stderr,
        )
        return 2

    (outdir / "results.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    summary = [
        "# Client x media matrix",
        "",
        "| Client | Format | Pass | Total |",
        "| --- | --- | ---: | ---: |",
    ]
    # The formats come from the rows, not from --formats: a control run records
    # format `control`, which no default format name would ever match.
    for client in clients:
        for fmt in sorted({row["format"] for row in rows}):
            subset = [r for r in rows if r["client"] == client and r["format"] == fmt]
            if subset:
                summary.append(
                    f"| {client} | {fmt} | {sum(r['pass'] for r in subset)} | {len(subset)} |"
                )
    (outdir / "summary.md").write_text("\n".join(summary) + "\n")
    print("\n".join(summary))
    return 0


if __name__ == "__main__":
    sys.exit(main())
