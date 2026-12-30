#!/bin/bash
# Run only on trusted branches. The checkout is clean, not sandboxed.
set -euo pipefail
repo=l0rdenny/flag-companion
sha=$(git rev-parse HEAD)
branch=$(git symbolic-ref --short HEAD)
git check-ref-format --branch "$branch" >/dev/null
if [[ "$branch" == main || -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "Commit tracked changes on a feature branch first." >&2
  exit 1
fi
owner=$(gh api user --jq .login)
[[ "$owner" == l0rdenny ]] || { echo "Use the l0rdenny GitHub account." >&2; exit 1; }
remote_sha() {
  gh api "repos/$repo/git/ref/heads/$1" --jq .object.sha
}
base=$(remote_sha main)
[[ "$base" =~ ^[0-9a-f]{40}$ ]] && git merge-base --is-ancestor "$base" "$sha" || {
  echo "Fetch and integrate the current main before testing." >&2
  exit 1
}
check_refs() {
  [[ "$(remote_sha "$branch")" == "$sha" && "$(remote_sha main)" == "$base" ]] || {
    echo "Push this branch and ensure main has not advanced." >&2
    exit 1
  }
}
check_refs
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone --quiet --no-local --no-checkout . "$tmp/src"
git -C "$tmp/src" checkout --quiet --detach "$sha"
status() {
  gh api --silent -X POST "repos/$repo/statuses/$sha" \
    -f context=flag-companion/local -f state="$1" -f description="main=$base"
}
status pending
# Redirecting stdin alone still allows interactive shells to open /dev/tty.
# Start a separate session and forward cancellation to the build group.
if python3 - "$tmp/src" <<'PYTHON'
import os
import signal
import subprocess
import sys

build = subprocess.Popen(
    ["make", "test", "XCODEBUILD_FLAGS=CODE_SIGNING_ALLOWED=NO -skipPackagePluginValidation"],
    cwd=sys.argv[1], stdin=subprocess.DEVNULL, start_new_session=True,
)
try:
    sys.exit(build.wait(timeout=1800))
except (KeyboardInterrupt, subprocess.TimeoutExpired):
    os.killpg(build.pid, signal.SIGKILL)
    build.wait()
    sys.exit("Local build interrupted or exceeded 30 minutes.")
PYTHON
then
  check_refs
  status success
  echo "Published local success for $sha (main $base)."
else
  status failure
  exit 1
fi
