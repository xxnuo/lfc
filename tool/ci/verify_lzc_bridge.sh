#!/usr/bin/env bash
set -euo pipefail

dist_dir="${DIST_DIR:-dist}"

case "${PLATFORM:-}" in
  android)
    for apk in "$dist_dir"/*.apk; do
      list="$(unzip -l "$apk")"
      grep -q 'liblzc_bridge\.so' <<< "$list" || { echo "::error::Missing liblzc_bridge.so in $apk"; exit 1; }
    done
    ;;
  linux)
    binary_name="${LINUX_BINARY_NAME:-lfc}"
    list="$(dpkg-deb -c "$dist_dir"/*.deb)"
    grep -q "/opt/${binary_name}/lzc-bridge\$" <<< "$list" || { echo "::error::Missing lzc-bridge in deb"; exit 1; }
    ;;
  windows)
    DIST_DIR="$dist_dir" pwsh -NoProfile -Command '
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      $zip = Get-Item "$env:DIST_DIR/*-portable.zip"
      $archive = [System.IO.Compression.ZipFile]::OpenRead($zip.FullName)
      $found = $archive.Entries | Where-Object { $_.FullName -eq "lzc-bridge.exe" }
      $archive.Dispose()
      if (-not $found) { Write-Error "Missing lzc-bridge.exe in $($zip.Name)"; exit 1 }
    '
    ;;
  macos)
    mount_dir="${RUNNER_TEMP:-.tmp}/dmg-check"
    mkdir -p "$mount_dir"
    hdiutil attach -nobrowse -readonly -mountpoint "$mount_dir" "$dist_dir"/*.dmg
    trap 'hdiutil detach "$mount_dir" -quiet || true' EXIT
    sidecar=("$mount_dir"/*.app/Contents/MacOS/lzc-bridge)
    test -x "${sidecar[0]}" || { echo "::error::Missing lzc-bridge in dmg"; exit 1; }
    if [ -n "${ARCH:-}" ]; then
      expected=$([ "$ARCH" = "arm64" ] && echo "arm64" || echo "x86_64")
      actual="$(lipo -archs "${sidecar[0]}")"
      grep -qw "$expected" <<< "$actual" || { echo "::error::Expected lzc-bridge slice $expected, got $actual"; exit 1; }
    fi
    ;;
  *)
    echo "::error::Unknown platform ${PLATFORM:-}"
    exit 1
    ;;
esac
