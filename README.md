# Flag Companion

A native macOS companion for CTF players: an embedded terminal that records your session as structured events, with Markdown notes and screenshots kept next to it, one folder per challenge.

> **In development for v0.1.** You can work on a challenge with terminal tabs, Markdown notes and local session logs. Recording starts automatically and can be paused per tab. See [what gets recorded](#what-flag-companion-records).

## Why

When you come back to a challenge, it can be hard to tell which command produced a useful result. Flag Companion keeps a log for each terminal alongside your own notes, so you can retrace the work later.

## Try a local session

1. Create a CTF and a challenge. The library defaults to `~/CTFs`. Use **File → Choose Root Folder…** to change it.
2. Use **Create & Open** for a new challenge. Open an existing challenge with Return or a double-click. Each terminal starts in the challenge’s `files/` folder. Use ⌘T to open another tab.
3. With zsh, run `pwd` and `false`. Write a note in **Findings** and close the tab with ⌘W.
4. In the library, choose **Show in Finder** from the challenge’s context menu. Check `notes/findings.md` and the new file in `logs/`. With shell integration working, the two commands should have exit codes 0 and 1.

Notes format Markdown as you type. Move the cursor to a line to reveal its syntax. Click the eye for a read-only preview. You can add custom note tabs and record a flag from the library. The setup assistant is still planned. See the [v0.1 backlog](docs/spec-v0.1.md#v01-backlog).

## Library and appearance

Opening a challenge replaces the library in the same window. Use the back arrow or ⌘[ to return to the library. This saves notes and ends the challenge’s terminal sessions, asking first if a command is running.

The library groups challenges by CTF and category. Click a folder to expand it, use **New Challenge** beside its name, or search by CTF, challenge name or category. Return in search opens the first visible match. The three most recently opened challenges in this library have one-click shortcuts. The app keeps the most recent 30 paths for those shortcuts and separately remembers the last opening time for each challenge in local preferences. A dash means no timestamp is available, including for older sessions.

**New CTF** opens an inline form and takes you straight to the first challenge form after creation. Use the category menu for custom categories and optional points. Press Return to create or Escape to cancel.

Open **Settings** (⌘,) to choose from twelve dark themes, including Unix and Oficina. Flag Companion is the default. Turn off **Sync terminal with app** to choose a separate terminal palette. Switching themes updates open tabs without restarting the shell.

The **+** after the last tab adds a terminal or note. Drag tabs within either strip to rearrange them for this session. When tabs overflow, scroll horizontally or use the down chevron to choose any open tab. Wider panels also show arrows for scrolling one tab at a time without changing the selection. Closing a note with **×** saves it and hides its tab for this session. Choose **+** to reopen it. To delete a custom note, right-click its tab and choose **Move to Trash**.

Jump to **Context**, **Findings** or **Screenshots** with ⌥⌘1, ⌥⌘2 or ⌥⌘3. Drop an image directly into the Markdown editor to save it in **Screenshots** and insert its link at the drop point. In **Screenshots**, drop an image or paste it with ⌘V. Select a thumbnail for Quick Look. The link button copies Markdown relative to the challenge root (\`prints/\`). Right-click for a link relative to a Markdown file in \`notes/\` (\`../prints/\`). Images stay in the challenge folder in their original format.

Use **Notes** (⌥⌘0) to hide or show the notes pane. **Send to Findings** also works while the pane is hidden. The ellipsis menu holds the highlight and selection actions.

## What Flag Companion records

Each terminal creates a plain-text JSON Lines file in `logs/`. Session metadata includes the host, shell, tab name, directory and timestamps. With zsh integration, the log includes confirmed commands, output, duration and exit status when available. Long commands, including SSH, save output progressively. Read the command’s `raw_chunk` entries in sequence followed by the remaining text in `command_end`. Without remote integration, individual SSH commands appear only as echoed text.

The recorder reads terminal output. When vim or less switches to the alternate screen, the tab shows **Not tracked** and the recorder discards screen updates. The log marks the gap when a command ID is available. With zsh markers it discards the prompt and line editor echo. Without markers, raw output can include echoed typing, even text you later erase. Commands and output can contain secrets. The recorder reports write failures to the macOS system log.

The app creates session logs with mode `0600` and challenge directories with mode `0700`. Logs are local and unencrypted. There is no automatic redaction. If a log cannot be opened or written, the terminal keeps running and the toolbar indicates a recording problem.

If a tab shows **Recording stopped**, the recorder fell behind the terminal. That shell stays open, but further activity in it will not be saved. Open a new tab to record again. The log ends with `recording_overflow` when space permits.

## Working with evidence

The Terminal menu and bottom bar act on the active tab. Highlight input (⌃⌘I) or output (⌃⌘O) for its last completed command. Undo a highlight with ⌘Z. Send to Findings (⌃⌘A) appends a fenced Markdown block without switching notes. For output larger than 64 KiB, the block keeps both ends and reports the omitted byte count. This preview limit does not change the log.

During a running SSH command, select text and use Save Selection as Evidence (⌃⌘E). This saves a separate copy in the log, up to 1 MiB, even before a command finishes. Check the selection for secrets.

Pause (⌃⌘P) before running a private command. The gray dot marks a paused tab. The shell, terminal scrollback and shell history continue. A command started while paused stays excluded through its end. If you pause during a recorded command and resume before it ends, its output resumes with a gap. Recorded text stays on disk. Pausing clears the tab's highlight undo history. Resuming does not prevent a later command or explicit selection from exposing private text.

## Challenge storage

Each challenge starts with a provisional **250 MiB** shared across its tabs. The storage menu in the challenge toolbar shows usage and adds 250 MiB at a time. The limit covers `logs/`, `notes/`, `prints/` and `history/`. Working files in `files/` are excluded. No space is preallocated.

At 80% usage the menu warns you. The last 5% is reserved for notes and metadata. Output blocks that would cross the recording limit are skipped. Look for `output_omitted` or `truncated: true` when metadata still fits. Expanding the allowance lets new output through. It cannot recover skipped text. If a note cannot be saved, expand before closing the window.

## Requirements

- macOS 27 on Apple silicon
- Xcode 27, to build from source

## Building from source

```bash
git clone https://github.com/itaargino/flag-companion.git
cd flag-companion
make test
```

Open `FlagCompanion/FlagCompanion.xcodeproj` in Xcode and run the `FlagCompanion` scheme. To sign the app locally, choose your own team under Signing & Capabilities.

## Project structure

| Path | Contents |
| --- | --- |
| `FlagCompanion/` | The macOS app (SwiftUI) |
| `FlagCompanionKit/` | Swift package with `TerminalKit`, `SessionKit`, `LogStore` and `ChallengeLibrary` |
| `spikes/` | PTY and zsh experiments with notes |
| `docs/` | Specification and architecture decision records |

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow, code style and testing rules.

## License

[MIT](LICENSE)
