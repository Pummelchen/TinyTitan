#!/usr/bin/env python3.13
"""The client x media matrix must not report a run it never made.

`benchmark/media_client_matrix.py` is the TT-151 harness: it attaches a fixture
through each terminal agent and records one row per (client, file, outcome).
Measured against the harness as it stood at `04000244`, driven from an empty
tree with no fixture under it:

    --formats photos,pdf,videos   exit 0, results.jsonl empty, summary.md header only
    --controls                    exit 0, the same empty record
    --subjects banana             exit 0, the same empty record

`media_control/` is not in the repository, so the control arm -- the one that
proves a pass came from the media rather than from the file name -- could never
run, and said so by exiting 0 over an empty table. A resumed run was the same
shape one step later: every row already recorded, `rows` empty, and
`results.jsonl` plus `summary.md` overwritten with nothing. The corpus carried a
third: a client that ran here before leaves its own state next to the fixture
(`media_test/photos/.codewhale/`), the glob counted it as a fixture, and the
`api` adapter raised out of `mime()` on a suffix it has no entry for -- which
killed the run before it wrote its record at all.

These tests drive `main()` in a temp tree with `run()` stubbed, so no client, no
server and no model is involved. They pin the refusal at 2 (the code the
harness's siblings answer with for a measurement that does not exist), the
directory and filters each refusal names, that a refusal writes nothing, that a
stray corpus entry is named and skipped, and that a measured row still carries
the subject `media_test/manifest.json` holds rather than the file name.

    cd benchmark && python3 -m unittest test_media_client_matrix -v
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
HARNESS = ROOT / "benchmark" / "media_client_matrix.py"


def load_harness():
    spec = importlib.util.spec_from_file_location("media_client_matrix", HARNESS)
    if spec is None or spec.loader is None:
        raise AssertionError(f"cannot load {HARNESS} as a module")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


harness = load_harness()


class MediaClientMatrix(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = pathlib.Path(tmp.name).resolve()
        previous = os.getcwd()
        os.chdir(self.root)
        self.addCleanup(os.chdir, previous)
        self.addCleanup(setattr, harness, "run", harness.run)
        harness.run = lambda cmd, env=None, stdin=None, timeout=600: (0, "apple")
        # RUN_CWD is resolved when the module is imported, so it would point
        # into this checkout; the scratch tree belongs in the temp tree.
        self.addCleanup(setattr, harness, "RUN_CWD", harness.RUN_CWD)
        harness.RUN_CWD = self.root / ".build" / "media-run"

    def drive(self, *args: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        argv = sys.argv
        sys.argv = ["media_client_matrix.py", *args]
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = harness.main()
        finally:
            sys.argv = argv
        return code, out.getvalue(), err.getvalue()

    def fixture(self, directory: str, name: str, subject: str | None = None) -> pathlib.Path:
        path = self.root / "media_test" / directory / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"not really media")
        if subject is not None:
            manifest = self.root / "media_test" / "manifest.json"
            table = json.loads(manifest.read_text(encoding="utf-8")) if manifest.exists() else {}
            table[f"{directory}/{name}"] = subject
            manifest.write_text(json.dumps(table), encoding="utf-8")
        return path

    def rows(self, outdir: str = "out") -> list[dict]:
        text = (self.root / outdir / "results.jsonl").read_text(encoding="utf-8")
        return [json.loads(line) for line in text.splitlines() if line]

    def testAnEmptyTreeIsRefusedAndWritesNothing(self) -> None:
        code, _, err = self.drive()
        self.assertEqual(code, 2)
        self.assertIn("media_test/*/*", err)
        self.assertIn("--formats photos,pdf,videos", err)
        self.assertIn("nothing was written", err)
        self.assertFalse((self.root / ".build").exists())

    def testTheAbsentControlsDirectoryIsNamed(self) -> None:
        code, _, err = self.drive("--controls")
        self.assertEqual(code, 2)
        self.assertIn("media_control/", err)
        self.assertFalse((self.root / ".build").exists())

    def testASubjectFilterThatMatchesNothingIsRefused(self) -> None:
        self.fixture("photos", "03671ed2.jpg", "apple")
        code, _, err = self.drive("--subjects", "banana")
        self.assertEqual(code, 2)
        self.assertIn("--subjects banana", err)
        self.assertFalse((self.root / "out").exists())

    def testAFormatFilterThatMatchesNothingIsRefused(self) -> None:
        self.fixture("photos", "03671ed2.jpg", "apple")
        code, _, err = self.drive("--formats", "pdf")
        self.assertEqual(code, 2)
        self.assertIn("--formats pdf", err)
        self.assertFalse((self.root / "out").exists())

    def testAClientStateDirectoryIsNamedAndSkipped(self) -> None:
        self.fixture("photos", "03671ed2.jpg", "apple")
        state = self.root / "media_test" / "photos" / ".codewhale" / "state"
        state.mkdir(parents=True)
        code, _, err = self.drive("--clients", "opencode", "--formats", "photos", "--out", "out")
        self.assertEqual(code, 0)
        self.assertIn("skip media_test/photos/.codewhale: not a media fixture", err)
        self.assertEqual([row["file"] for row in self.rows()], ["03671ed2.jpg"])

    def testAMeasuredRowCarriesTheManifestSubject(self) -> None:
        self.fixture("photos", "03671ed2.jpg", "apple")
        code, _, _ = self.drive("--clients", "opencode", "--formats", "photos", "--out", "out")
        self.assertEqual(code, 0)
        row = self.rows()[0]
        self.assertEqual(row["subject"], "apple")
        self.assertTrue(row["pass"])
        self.assertIn(
            "| opencode | photos | 1 | 1 |",
            (self.root / "out" / "summary.md").read_text(encoding="utf-8"),
        )
        # The clients run in a scratch tree; without it every row is 127.
        self.assertTrue(harness.RUN_CWD.is_dir())

    def testAControlRunReportsItsOwnRows(self) -> None:
        control = self.root / "media_control" / "apple.jpg"
        control.parent.mkdir(parents=True)
        control.write_bytes(b"not really media")
        code, _, _ = self.drive("--controls", "--clients", "opencode", "--out", "out")
        self.assertEqual(code, 0)
        self.assertIn(
            "| opencode | control | 1 | 1 |",
            (self.root / "out" / "summary.md").read_text(encoding="utf-8"),
        )

    def testAnUnsupportedFormatIsRecordedWithTheManifestSubject(self) -> None:
        self.fixture("videos", "04762492.mp4", "apple")
        code, _, _ = self.drive("--clients", "opencode", "--formats", "videos", "--out", "out")
        self.assertEqual(code, 0)
        row = self.rows()[0]
        self.assertTrue(row["unsupported"])
        self.assertFalse(row["pass"])
        self.assertEqual(row["subject"], "apple")

    def testAResumedRunThatMeasuresNothingLeavesTheRecordAlone(self) -> None:
        self.fixture("photos", "03671ed2.jpg", "apple")
        args = ("--clients", "opencode", "--formats", "photos", "--out", "out")
        self.assertEqual(self.drive(*args)[0], 0)
        results = (self.root / "out" / "results.jsonl").read_text(encoding="utf-8")
        summary = (self.root / "out" / "summary.md").read_text(encoding="utf-8")
        code, _, err = self.drive(*args)
        self.assertEqual(code, 2)
        self.assertIn("already recorded", err)
        self.assertEqual((self.root / "out" / "results.jsonl").read_text(encoding="utf-8"), results)
        self.assertEqual((self.root / "out" / "summary.md").read_text(encoding="utf-8"), summary)

    def testAProbeOfANonMediaFileIsRefused(self) -> None:
        (self.root / "notes.txt").write_text("not media", encoding="utf-8")
        with self.assertRaises(SystemExit) as caught:
            self.drive("--file", "notes.txt", "--client", "opencode")
        self.assertIn("not a media fixture", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
