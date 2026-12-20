"""Check one completed Flag Companion SSH command without printing session data.

In a fresh tab, connect with ssh. On a GNU/Linux host run
    seq -f 'FC-E7-%05g' 30000 38000
then exit the remote shell. From the project root in macOS Terminal run
    python3 -I FlagCompanionKit/scripts/verify-ssh-log.py /path/to/log.jsonl
The optional --check-secret prompts privately on the local TTY. Never pass
a password as an argument. A match can also be incidental, especially for
short strings. Inspect matches locally.
"""
import argparse
import getpass
import json
import re
import sys
import warnings
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(lines, secret=None):
    command = None
    blocks = 0
    tail = ""
    pending = ""
    next_row = 30000
    finished = False
    seen_secret = False
    for index, line in enumerate(lines, 1):
        event = json.loads(line)
        require(isinstance(event, dict) and event.get("seq") == index, "Invalid sequence.")
        kind = event.get("type")
        if kind == "command_start" and command is None:
            if re.match(r"^\s*(?:/usr/bin/)?ssh\s", event.get("cmd", "")):
                command = event.get("id")
                require(bool(command), "Missing SSH command ID.")
            continue
        if command is None or finished:
            continue
        require(kind != "command_start", "Unexpected shell marker during SSH.")
        require(kind != "output_omitted", "Recording hit its storage limit.")
        if kind not in ("raw_chunk", "command_end"):
            continue
        require(event.get("id") == command, "Mismatched command ID.")
        text = event["output"]
        if secret and secret in tail + text:
            seen_secret = True
        tail = (tail + text)[-len(secret):] if secret else ""
        chunk = pending + text
        for match in re.finditer(r"FC-E7-([0-9]{5})", chunk):
            require(int(match[1]) == next_row, "Missing, duplicated or reordered test row.")
            next_row += 1
        pending = chunk[-10:]  # a test token is eleven characters
        if kind == "raw_chunk":
            blocks += 1
        else:
            require(event.get("exit") == 0, "SSH did not exit normally.")
            require(event.get("truncated") is False, "Output was truncated.")
            finished = True
    require(command is not None and finished, "No completed SSH command found.")
    require(blocks > 0 and next_row == 38001, "Expected 8,001 rows and incremental output.")
    require(not seen_secret, "Possible secret match in SSH output. Review privately.")
    return blocks


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log", type=Path)
    parser.add_argument("--check-secret", action="store_true")
    args = parser.parse_args()
    secret = None
    if args.check_secret:
        warnings.simplefilter("error", getpass.GetPassWarning)
        secret = getpass.getpass("Local comparison only: ")
        require(bool(secret), "Empty comparison string.")
    with args.log.open(encoding="utf-8") as lines:
        blocks = verify(lines, secret)
    print(f"PASS: 8001 ordered rows, {blocks} raw chunks, exit 0, no truncation.")
    if secret:
        print("Comparison string absent from SSH output.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, TypeError, UnicodeError, json.JSONDecodeError, getpass.GetPassWarning, EOFError):
        sys.exit("Could not read the log or obtain private input.")
    except ValueError as error:
        sys.exit(str(error))
