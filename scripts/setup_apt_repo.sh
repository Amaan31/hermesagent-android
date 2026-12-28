#!/data/data/com.termux/files/usr/bin/bash
# Configure Amaan31's signed Termux APT repository for Hermes Agent.
set -Eeuo pipefail

EXPECTED_PREFIX=/data/data/com.termux/files/usr
[ "${PREFIX:-}" = "$EXPECTED_PREFIX" ] || { echo "Run inside official Termux." >&2; exit 1; }
[ "$(dpkg --print-architecture 2>/dev/null || true)" = aarch64 ] || { echo "Only Termux aarch64 is supported." >&2; exit 1; }

APT_BASE_URL="${HERMES_APT_URL:-https://amaan31.github.io/hermesagent-android}"
RAW_KEY_URL="${HERMES_RAW_KEY_URL:-https://raw.githubusercontent.com/Amaan31/hermesagent-android/main/apt-signing-key.asc}"
EXPECTED_FINGERPRINT="98506DF5DF8496B5A57D0FB92359BF8DC540DD60"
KEYRING_DIR="$PREFIX/etc/apt/keyrings"
KEYRING_FILE="$KEYRING_DIR/amaan31-hermes.gpg"
SOURCES_DIR="$PREFIX/etc/apt/sources.list.d"
SOURCE_LIST="$SOURCES_DIR/amaan31-hermes.list"
# Any older entry pointing at this same repository (for example a manually
# created hermes-agent.list with a different signed-by keyring) makes APT
# fail with a Signed-By conflict once amaan31-hermes.list is written.
# Consolidate them away first, before any apt-get update runs, so exactly
# one entry for this repository remains: the one written below.
REPO_MARKER="amaan31.github.io/hermesagent-android"

consolidate_old_sources() {
  local file tmp
  mkdir -p "$SOURCES_DIR"
  for file in "$PREFIX/etc/apt/sources.list" "$SOURCES_DIR"/*.list; do
    [ -f "$file" ] || continue
    grep -qF -e "$REPO_MARKER" -e "$APT_BASE_URL" "$file" 2>/dev/null || continue
    tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-sources.XXXXXX")"
    grep -vF -e "$REPO_MARKER" -e "$APT_BASE_URL" "$file" > "$tmp" || true
    if grep -q '[^[:space:]#]' "$tmp"; then
      mv -f "$tmp" "$file"
    else
      rm -f "$tmp" "$file"
    fi
    echo "Consolidated duplicate APT source for this repository: $file"
  done
  for file in "$SOURCES_DIR"/*.sources; do
    [ -f "$file" ] || continue
    grep -qF -e "$REPO_MARKER" -e "$APT_BASE_URL" "$file" 2>/dev/null || continue
    tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-sources.XXXXXX")"
    awk -v marker="$REPO_MARKER" -v url="$APT_BASE_URL" \
      'BEGIN { RS = ""; ORS = "\n\n" } index($0, marker) == 0 && index($0, url) == 0 { print }' \
      "$file" > "$tmp"
    if grep -q '[^[:space:]#]' "$tmp"; then
      mv -f "$tmp" "$file"
    else
      rm -f "$tmp" "$file"
    fi
    echo "Consolidated duplicate APT source for this repository: $file"
  done
}
consolidate_old_sources

export DEBIAN_FRONTEND=noninteractive TERMUX_PKG_NO_MIRROR_SELECT=1
if ! command -v curl >/dev/null 2>&1 || ! command -v gpg >/dev/null 2>&1; then
  apt-get -o Acquire::Retries=5 update
  apt-get -o Acquire::Retries=5 --no-remove install -y ca-certificates curl gnupg libgcrypt libgpg-error
fi

tmp_gpg="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/amaan31-gpg.XXXXXX")"
chmod 700 "$tmp_gpg"
trap 'rm -rf "$tmp_gpg"' EXIT

key_asc="$tmp_gpg/apt-signing-key.asc"
if ! curl -fsSL --retry 5 --retry-all-errors "$APT_BASE_URL/apt-signing-key.asc" -o "$key_asc" 2>/dev/null; then
  curl -fsSL --retry 5 --retry-all-errors "$RAW_KEY_URL" -o "$key_asc"
fi

GNUPGHOME="$tmp_gpg" gpg --batch --import "$key_asc" >/dev/null 2>&1
actual_fpr="$(GNUPGHOME="$tmp_gpg" gpg --batch --with-colons --list-keys | awk -F: '/^fpr:/ {print $10; exit}')"
[ "$actual_fpr" = "$EXPECTED_FINGERPRINT" ] || { echo "Unexpected key fingerprint: $actual_fpr" >&2; exit 1; }

mkdir -p "$KEYRING_DIR" "$SOURCES_DIR"
GNUPGHOME="$tmp_gpg" gpg --batch --yes --export "$EXPECTED_FINGERPRINT" > "$KEYRING_FILE.tmp"
chmod 0644 "$KEYRING_FILE.tmp"
mv -f "$KEYRING_FILE.tmp" "$KEYRING_FILE"

printf 'deb [arch=aarch64 signed-by=%s] %s stable main\n' "$KEYRING_FILE" "$APT_BASE_URL" > "$SOURCE_LIST"
# Before the first APT publication the signed source is configured but has no
# Release file yet; the recovery installer must still proceed with its pinned
# direct package download. Once InRelease exists, apt-get update must succeed.
if curl -fsSL --retry 3 --retry-all-errors -o /dev/null "$APT_BASE_URL/dists/stable/InRelease" 2>/dev/null; then
  apt-get -o Acquire::Retries=5 update
  echo "Configured signed APT repository: $APT_BASE_URL ($EXPECTED_FINGERPRINT)"
else
  echo "Signed APT source configured; repository not published yet, it activates on first publication: $APT_BASE_URL ($EXPECTED_FINGERPRINT)"
fi
