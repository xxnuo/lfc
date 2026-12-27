#!/usr/bin/env bash
set -euo pipefail

MANIFEST_PATH="${MANIFEST_PATH:-dist/manifest.json}"
TAG="${TAG:?TAG is required (e.g. v0.9.7-5)}"
SSH_KEY_PATH="${SSH_KEY_PATH:?SSH_KEY_PATH is required}"
AUR_REPO="${AUR_REPO:-ssh://aur@aur.archlinux.org/lfc.git}"
AUR_BRANCH="${AUR_BRANCH:-master}"
DRY_RUN="${DRY_RUN:-0}"

if [[ ! -f "$MANIFEST_PATH" ]]; then
  echo "Manifest not found: $MANIFEST_PATH" >&2
  exit 1
fi
if [[ ! -f "$SSH_KEY_PATH" ]]; then
  echo "SSH key not found: $SSH_KEY_PATH" >&2
  exit 1
fi

AMD_NAME=$(jq -er '.artifacts[] | select(.os == "linux" and .arch == "amd64" and (.name | endswith(".rpm"))) | .name' "$MANIFEST_PATH")
AMD_SHA=$(jq -er '.artifacts[] | select(.os == "linux" and .arch == "amd64" and (.name | endswith(".rpm"))) | .sha256' "$MANIFEST_PATH")
ARM_NAME=$(jq -er '.artifacts[] | select(.os == "linux" and .arch == "arm64" and (.name | endswith(".rpm"))) | .name' "$MANIFEST_PATH")
ARM_SHA=$(jq -er '.artifacts[] | select(.os == "linux" and .arch == "arm64" and (.name | endswith(".rpm"))) | .sha256' "$MANIFEST_PATH")

TAG_NO_V="${TAG#v}"
BASE_VER="${TAG_NO_V%%-*}"

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

chmod 600 "$SSH_KEY_PATH"
SSH_CMD="ssh -i $SSH_KEY_PATH -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

GIT_SSH_COMMAND="$SSH_CMD" git clone --depth 1 --branch "$AUR_BRANCH" "$AUR_REPO" "$WORK_DIR/aur"

python3 - "$WORK_DIR/aur" "$TAG_NO_V" "$BASE_VER" "$AMD_NAME" "$AMD_SHA" "$ARM_NAME" "$ARM_SHA" <<'PY'
import re
import sys
from pathlib import Path

aur_dir = Path(sys.argv[1])
tag_no_v, base_ver, amd_name, amd_sha, arm_name, arm_sha = sys.argv[2:8]

pkgbuild_path = aur_dir / "PKGBUILD"
srcinfo_path = aur_dir / ".SRCINFO"
pkgbuild = pkgbuild_path.read_text(encoding="utf-8")
srcinfo = srcinfo_path.read_text(encoding="utf-8")

old_pkgver_m = re.search(r'^pkgver=(.+)$', pkgbuild, re.MULTILINE)
old_pkgrel_m = re.search(r'^pkgrel=(\d+)$', pkgbuild, re.MULTILINE)
old_tag_m = re.search(r'^_tag=(.+)$', pkgbuild, re.MULTILINE)
if not (old_pkgver_m and old_pkgrel_m and old_tag_m):
    raise SystemExit("Failed to parse pkgver/pkgrel/_tag from PKGBUILD")

old_pkgver = old_pkgver_m.group(1).strip()
old_pkgrel = int(old_pkgrel_m.group(1).strip())
old_tag = old_tag_m.group(1).strip()

if old_tag == tag_no_v and amd_sha in pkgbuild and arm_sha in pkgbuild:
    print(f"AUR package already up to date for {tag_no_v}")
    sys.exit(0)

new_pkgrel = 1 if base_ver != old_pkgver else old_pkgrel + 1

def replace_once(pattern: str, repl: str, text: str, label: str, *, flags: int = re.MULTILINE) -> str:
    new_text, count = re.subn(pattern, repl, text, count=1, flags=flags)
    if count != 1:
        raise SystemExit(f"Failed to update {label}")
    return new_text

pkgbuild = replace_once(r'^pkgver=[^\n]+', f'pkgver={base_ver}', pkgbuild, 'PKGBUILD pkgver')
pkgbuild = replace_once(r'^pkgrel=\d+', f'pkgrel={new_pkgrel}', pkgbuild, 'PKGBUILD pkgrel')
pkgbuild = replace_once(r'^_tag=[^\n]+', f'_tag={tag_no_v}', pkgbuild, 'PKGBUILD _tag')
pkgbuild = replace_once(
    r"(sha256sums_x86_64=\(\n\s*')[0-9a-f]{64}(')",
    rf"\g<1>{amd_sha}\g<2>",
    pkgbuild,
    'PKGBUILD sha256sums_x86_64',
)
pkgbuild = replace_once(
    r"(sha256sums_aarch64=\(\n\s*')[0-9a-f]{64}(')",
    rf"\g<1>{arm_sha}\g<2>",
    pkgbuild,
    'PKGBUILD sha256sums_aarch64',
)

url_m = re.search(r"^url='([^']+)'", pkgbuild, re.MULTILINE)
if not url_m:
    raise SystemExit("Failed to parse url from PKGBUILD")
repo_url = url_m.group(1)

amd_source = f"{amd_name}::{repo_url}/releases/download/v{tag_no_v}/{amd_name}"
arm_source = f"{arm_name}::{repo_url}/releases/download/v{tag_no_v}/{arm_name}"

srcinfo = replace_once(r'^(\tpkgver = )[^\n]+', rf'\g<1>{base_ver}', srcinfo, '.SRCINFO pkgver')
srcinfo = replace_once(r'^(\tpkgrel = )[^\n]+', rf'\g<1>{new_pkgrel}', srcinfo, '.SRCINFO pkgrel')
srcinfo = replace_once(r'^(\tsource_x86_64 = )[^\n]+', rf'\g<1>{amd_source}', srcinfo, '.SRCINFO source_x86_64')
srcinfo = replace_once(r'^(\tsha256sums_x86_64 = )[^\n]+', rf'\g<1>{amd_sha}', srcinfo, '.SRCINFO sha256sums_x86_64')
srcinfo = replace_once(r'^(\tsource_aarch64 = )[^\n]+', rf'\g<1>{arm_source}', srcinfo, '.SRCINFO source_aarch64')
srcinfo = replace_once(r'^(\tsha256sums_aarch64 = )[^\n]+', rf'\g<1>{arm_sha}', srcinfo, '.SRCINFO sha256sums_aarch64')

pkgbuild_path.write_text(pkgbuild, encoding="utf-8")
srcinfo_path.write_text(srcinfo, encoding="utf-8")
PY

cd "$WORK_DIR/aur"
if git diff --quiet -- PKGBUILD .SRCINFO; then
  echo "AUR package already up to date for $TAG_NO_V"
  exit 0
fi

git diff -- PKGBUILD .SRCINFO
if [[ "$DRY_RUN" == "1" ]]; then
  echo "DRY_RUN=1: skipping commit and push"
  exit 0
fi

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add PKGBUILD .SRCINFO
git commit -m "chore: update lfc to ${TAG_NO_V}"
GIT_SSH_COMMAND="$SSH_CMD" git push origin "$AUR_BRANCH"
echo "Updated AUR package to ${TAG_NO_V}"
