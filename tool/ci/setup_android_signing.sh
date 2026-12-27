#!/usr/bin/env bash
set -euo pipefail

KEYS_REPO="${LFC_KEYS_REPO:-xxnuo/lfc-keys}"

if [[ -n "${LFC_KEYS_DEPLOY_KEY:-}" ]]; then
  WORK_DIR=$(mktemp -d)
  trap 'rm -rf "$WORK_DIR"' EXIT

  KEY_FILE="$WORK_DIR/deploy.key"
  printf '%s\n' "$LFC_KEYS_DEPLOY_KEY" > "$KEY_FILE"
  chmod 600 "$KEY_FILE"

  SSH_CMD="ssh -i $KEY_FILE -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
  GIT_SSH_COMMAND="$SSH_CMD" git clone --depth 1 "git@github.com:${KEYS_REPO}.git" "$WORK_DIR/keys"

  cp "$WORK_DIR/keys/lfc-release.jks" android/app/keystore.jks
  chmod 600 android/app/keystore.jks

  set -a
  # shellcheck disable=SC1091
  source "$WORK_DIR/keys/android-keystore.env"
  set +a

  {
    printf 'keyAlias=%s\n' "${LFC_ANDROID_KEY_ALIAS:?LFC_ANDROID_KEY_ALIAS missing}"
    printf 'storePassword=%s\n' "${LFC_ANDROID_STORE_PASSWORD:?LFC_ANDROID_STORE_PASSWORD missing}"
    printf 'keyPassword=%s\n' "${LFC_ANDROID_KEY_PASSWORD:?LFC_ANDROID_KEY_PASSWORD missing}"
  } >> android/local.properties

  echo "Loaded Android release signing keystore from private repo ${KEYS_REPO}."
  exit 0
fi

if [[ -n "${KEYSTORE_BASE64:-}" ]] && [[ -n "${SIGNING_KEY_ALIAS:-}" ]] && [[ -n "${SIGNING_STORE_PASSWORD:-}" ]] && [[ -n "${SIGNING_KEY_PASSWORD:-}" ]]; then
  printf '%s' "$KEYSTORE_BASE64" | base64 --decode > android/app/keystore.jks
  chmod 600 android/app/keystore.jks
  {
    printf 'keyAlias=%s\n' "$SIGNING_KEY_ALIAS"
    printf 'storePassword=%s\n' "$SIGNING_STORE_PASSWORD"
    printf 'keyPassword=%s\n' "$SIGNING_KEY_PASSWORD"
  } >> android/local.properties
  echo "Loaded Android release signing keystore from secrets."
  exit 0
fi

echo "Android release signing keys not configured; using debug signing."
