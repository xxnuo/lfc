#!/usr/bin/env bash
set -euo pipefail

MANIFEST_PATH="${MANIFEST_PATH:-dist/manifest.json}"
TAG="${TAG:?TAG is required (e.g. v0.9.7-5)}"
SSH_KEY_PATH="${SSH_KEY_PATH:?SSH_KEY_PATH is required}"
TAP_REPO="${TAP_REPO:-git@github.com:xxnuo/homebrew-tap.git}"
TAP_BRANCH="${TAP_BRANCH:-main}"
CASK_PATH="${CASK_PATH:-Casks/lfc.rb}"
DRY_RUN="${DRY_RUN:-0}"

if [[ ! -f "$MANIFEST_PATH" ]]; then
  echo "Manifest not found: $MANIFEST_PATH" >&2
  exit 1
fi
if [[ ! -f "$SSH_KEY_PATH" ]]; then
  echo "SSH key not found: $SSH_KEY_PATH" >&2
  exit 1
fi

ARM_VERSION=$(jq -er '.artifacts[] | select(.os == "macos" and .arch == "arm64") | .version' "$MANIFEST_PATH")
ARM_SHA=$(jq -er '.artifacts[] | select(.os == "macos" and .arch == "arm64") | .sha256' "$MANIFEST_PATH")
AMD_SHA=$(jq -er '.artifacts[] | select(.os == "macos" and .arch == "amd64") | .sha256' "$MANIFEST_PATH")

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

chmod 600 "$SSH_KEY_PATH"
SSH_CMD="ssh -i $SSH_KEY_PATH -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

GIT_SSH_COMMAND="$SSH_CMD" git clone --depth 1 --branch "$TAP_BRANCH" "$TAP_REPO" "$WORK_DIR/tap"

TARGET_FILE="$WORK_DIR/tap/$CASK_PATH"
if [[ ! -f "$TARGET_FILE" ]]; then
  echo "Cask file not found: $TARGET_FILE" >&2
  exit 1
fi

python3 - "$TARGET_FILE" "$ARM_VERSION" "$ARM_SHA" "$AMD_SHA" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
version, arm_sha, amd_sha = sys.argv[2], sys.argv[3], sys.argv[4]
content = path.read_text(encoding="utf-8")

def replace_once(pattern: str, repl: str, text: str, label: str) -> str:
    new_text, count = re.subn(pattern, repl, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise SystemExit(f"Failed to update {label} in {path}")
    return new_text

content = replace_once(r'^(\s*version\s+)"[^"]+"', rf'\1"{version}"', content, "version")
content = replace_once(r'^(\s*sha256\s+arm:\s+)"[0-9a-f]{64}"', rf'\1"{arm_sha}"', content, "arm sha256")
content = replace_once(r'^(\s*intel:\s+)"[0-9a-f]{64}"', rf'\1"{amd_sha}"', content, "intel sha256")
content = replace_once(r'^(\s*name\s+)"[^"]+"', r'\1"LFC"', content, "name")

path.write_text(content, encoding="utf-8")
PY

cd "$WORK_DIR/tap"
if git diff --quiet -- "$CASK_PATH"; then
  echo "Homebrew cask already up to date for $ARM_VERSION"
  exit 0
fi

git diff -- "$CASK_PATH"
if [[ "$DRY_RUN" == "1" ]]; then
  echo "DRY_RUN=1: skipping commit and push"
  exit 0
fi

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add "$CASK_PATH"
git commit -m "chore: update lfc to ${ARM_VERSION}"
GIT_SSH_COMMAND="$SSH_CMD" git push origin "$TAP_BRANCH"
echo "Updated Homebrew tap to ${ARM_VERSION}"
