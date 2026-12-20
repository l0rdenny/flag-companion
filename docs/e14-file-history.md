# E14 — File history

**Status** · Capture policy agreed on 2026-12-20. Design and implementation pending. No release assigned.

## Goal

Two runs of `python3 decoder.py` can produce different results even though the command line is identical. A player reviewing the investigation should be able to compare saved revisions of the script alongside the terminal record.

[E7](spec-v0.1.md#e7--gaps-full-screen-and-ssh) describes gaps in terminal capture. E14 tracks changes in a challenge’s `files/` directory regardless of which editor made them. A terminal gap alone is no evidence that a file changed. A nearby revision alone cannot prove which bytes a process read.

## Agreed capture policy

| File or rule | Behavior |
| --- | --- |
| Eligible text and source files | Automatically preserve revisions when saved content changes. |
| Binary files | Preserve a snapshot only on explicit request. |
| Custom rules | Let the user include or exclude paths using patterns relative to `files/`. Inclusion keeps the file’s capture mode. |

For example, a player could exclude generated text under `build/` while keeping automatic history for `src/decoder.py`. Including `sample.bin` still requires a manual snapshot.

## Acceptance scenarios

- [ ] Save two distinct revisions of a script in vim, then a third in an external editor. Allow capture to finish after each save. Reopen the challenge and compare all three revisions in order.
- [ ] Open and quit vim without changing the script. Verify that its history is unchanged.
- [ ] Modify a binary twice. Verify that only the explicitly requested snapshot persists and that its bytes match the selected version.
- [ ] Exclude a generated directory and edit files inside and outside it. Verify that only eligible files outside it gain automatic revisions.
- [ ] Confirm that notes, logs, screenshots and history storage are outside the capture scope, including through symbolic links.

## Decisions before implementation

| Question | Options or trade-off |
| --- | --- |
| How are versions stored? | Compare full copies, content-addressed snapshots, Git and deltas. Consider recovery, disk usage and dependencies. |
| When is a change stable? | Compare a quiet period after writes with explicit checkpoints. Account for atomic saves, rapid edits, renames and deletion. |
| How are files classified? | Define handling for unknown encodings, extensionless scripts, large files and ambiguous content. |
| How do rules interact? | Choose pattern syntax, precedence, defaults, scope and whether a manual request can override an exclusion. |
| What happens during a recording pause? | Define whether capture pauses across the challenge or per terminal and how to avoid saving paused edits on resume. |
| How much history is retained? | Saved versions count toward the [shared challenge allowance](spec-v0.1.md#challenge-storage-budget). Decide per-file limits, retention rules, deletion controls and what happens when space runs out. |
| How does history relate to a command? | Decide whether to show timestamps alone or link explicit checkpoints to session and command IDs. |

Before shipping, document which file contents remain in history after the working copy changes or is removed. Include the behavior of exclusions and pause in the privacy review.
