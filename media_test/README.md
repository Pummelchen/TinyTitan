# media_test — the multimodal input corpus

Fixture media for the client × media matrix in TT-151 (issue #37): the same
twenty-five everyday subjects, each as a photograph, a one-page PDF and a short
clip, so a client's image, document and video attachment paths can all be
exercised on the same subject and the model's answer checked against what the
file contains.

| Directory | Format | What it holds |
| --- | --- | --- |
| `photos/` | JPEG | one still per subject, 420–960 px on the long edge |
| `pdf/` | PDF 1.4, one A4 page | a ReportLab sheet titled `<Subject> \| Everyday subjects` |
| `videos/` | MP4, H.264 | a clip of about 5 seconds per subject, at the still's dimensions |

The subject lives in `manifest.json`, not in the file name: **every fixture is
named by its CRC32** (`3f2a1b7c.jpg`). This is part of the test, not cosmetics.
Clients put the file path in their prompt, so a name like `apple.jpg` scores a
pass without any pixels being read — measured against the API with no attachment
at all, "what is the main subject? The file is …/apple.jpg" answers *Apple*. With
a neutral name, a pass means the media was read.

The manifest is the authority: `{"photos/<crc32>.jpg": "apple", …}` over the
twenty-five subjects airplane, apple, beach, bicycle, bird, boat, bus, butterfly,
car, cat, coffee, computer, cow, dog, fish, flower, horse, house, man, phone,
river, train, tree, waterfall, woman. The three directories carry the same
twenty-five subjects, which is what makes a cross-format answer comparable.

## Why it is committed

A matrix row that says "pi rendered `cat.jpg` and answered *cat*" says nothing if
the picture came from whatever was on the machine that day. The fixture is the
input the recorded answer was checked against, so it has to arrive with the
checkout. It is 31 MB in total — 28 MB of it the clips — and the largest single
file is 2.5 MB, well inside what a clone should carry.

Provenance: generated for this repository on 2026-12-07. The PDFs are ReportLab
output, the stills and clips were encoded with ffmpeg from synthetic scenes. This
is a fixture, not a training set, and it carries no third-party media.

`.DS_Store` in here is Finder's and is ignored; it is not part of the corpus.

## What does not use it

`tools/api-feature-check.py` builds its own minimal inputs — a solid-red page and
a solid-red clip — and needs nothing from this directory, because a server-side
check can synthesise what it sends. This corpus exists for the other half of the
matrix: attaching media through a client, which cannot be scripted from the
server side and needs a file a person can pick.
