#!/usr/bin/env bash
# Publish a signed APT repository (GitHub Pages / gh-pages branch layout).
# Usage: publish_apt.sh <hermes-agent_*.deb> <output-dir>
# Signing key: GNUPGHOME must contain the Amaan31 APT signing key.
# Private key is never committed; only apt-signing-key.asc (public) ships.
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
DEB="$(realpath -e -- "${1:?usage: publish_apt.sh <deb> <output-dir>}")"
mkdir -p -- "${2:?usage: publish_apt.sh <deb> <output-dir>}"
OUT="$(realpath -e -- "$2")"
test -f "$DEB"
KEY_ID="${APT_SIGNING_KEY_ID:?APT_SIGNING_KEY_ID environment variable is required}"
PASSPHRASE="${APT_SIGNING_PASSPHRASE:-}"
mkdir -p "$OUT/pool/main/h/hermes-agent" "$OUT/dists/stable/main/binary-aarch64"
cp "$DEB" "$OUT/pool/main/h/hermes-agent/"
cd "$OUT"
if command -v dpkg-scanpackages >/dev/null; then
  dpkg-scanpackages --arch aarch64 pool > dists/stable/main/binary-aarch64/Packages
else
  echo "dpkg-scanpackages required" >&2; exit 1
fi
gzip -kf dists/stable/main/binary-aarch64/Packages
cat > dists/stable/Release <<EOF
Origin: Amaan31
Label: Hermes Termux
Suite: stable
Codename: stable
Architectures: aarch64
Components: main
Description: Hermes Agent for Termux aarch64, signed APT repository
Date: $(date -Ru)
EOF
# Append hash sections
for algo in MD5Sum SHA256; do
  echo "$algo:" >> dists/stable/Release
  for f in dists/stable/main/binary-aarch64/Packages dists/stable/main/binary-aarch64/Packages.gz; do
    rel="${f#dists/stable/}"
    if [ "$algo" = MD5Sum ]; then h=$(md5sum "$f" | cut -d' ' -f1); else h=$(sha256sum "$f" | cut -d' ' -f1); fi
    printf ' %s %s %s\n' "$h" "$(stat -c%s "$f")" "$rel" >> dists/stable/Release
  done
done
gpg --batch --yes --pinentry-mode loopback --passphrase "$PASSPHRASE" \
  --default-key "$KEY_ID" --clearsign -o dists/stable/InRelease dists/stable/Release
gpg --batch --yes --pinentry-mode loopback --passphrase "$PASSPHRASE" \
  --default-key "$KEY_ID" -abs -o dists/stable/Release.gpg dists/stable/Release
cp -- "$REPO_ROOT/apt-signing-key.asc" "$OUT/apt-signing-key.asc"
deb_name="$(basename "$DEB")"
sed "s/__DEB_NAME__/$deb_name/g" "$REPO_ROOT/assets/landing.html" > "$OUT/index.html"
echo "APT repo ready in $OUT (signed by $KEY_ID)"
