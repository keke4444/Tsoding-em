#!/usr/bin/env bash
# Build a machine-specific offline bundle from the currently working installation.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT" "$WORK/bundle"/{config,elpa,site-lisp,apt-debs,gnupg}
VERSION="$(emacs --version | sed -n '1s/^GNU Emacs //p')"
[[ "$VERSION" == 30.2 ]] || { echo "Expected Emacs 30.2, got $VERSION"; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 supported"; exit 1; }

B="$WORK/bundle"
cp -a "$ROOT/.emacs" "$ROOT/.emacs.custom.el" "$ROOT/.emacs.local" "$ROOT/.emacs.rc" "$ROOT/.emacs.snippets" "$B/config/"
[[ -d "$HOME/.emacs.d/elpa" ]] && rsync -a --exclude='gnupg/private-keys-v1.d' "$HOME/.emacs.d/elpa/" "$B/elpa/"
[[ -d "$HOME/.emacs.d/site-lisp" ]] && rsync -a "$HOME/.emacs.d/site-lisp/" "$B/site-lisp/"
if [[ -d "$HOME/.emacs.d/elpa/gnupg" ]]; then
  rsync -a --exclude='private-keys-v1.d' "$HOME/.emacs.d/elpa/gnupg/" "$B/gnupg/"
fi
dpkg-query -W -f='${binary:Package}\t${Version}\n' emacs-gtk emacs-bin-common git curl ca-certificates astyle > "$B/system-packages.lock"
{
  echo "Emacs=$VERSION"
  echo "Architecture=$(dpkg --print-architecture)"
  echo "Kali=$(grep '^VERSION_ID=' /etc/os-release | cut -d= -f2- | tr -d '"')"
  echo "Built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Note=Offline bundle is specific to this Kali release and amd64 architecture."
} > "$B/BUILD-INFO"
# Download packages and dependencies for this host. Existing apt cache is included too.
sudo apt-get install --reinstall --download-only -y emacs-gtk emacs-bin-common git curl ca-certificates astyle || {
  echo "APT download-only failed; no complete system dependency archive can be guaranteed."
  exit 1
}
find /var/cache/apt/archives -maxdepth 1 -type f -name '*.deb' -exec cp -n {} "$B/apt-debs/" \;
# Record exact ELPA package directory versions.
find "$B/elpa" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort > "$B/elpa-packages.lock"
# Refuse to include GPG private keys or Emacs auth files.
find "$B" -type f \( -name 'auth-source*' -o -name 'authinfo*' -o -name '*.gpg' \) -print
tar -C "$WORK" -czf "$OUT/tsoding-emacs30-kali-amd64.tar.gz" bundle
sha256sum "$OUT/tsoding-emacs30-kali-amd64.tar.gz" > "$OUT/SHA256SUMS"
echo "Offline bundle: $OUT/tsoding-emacs30-kali-amd64.tar.gz"
echo "Checksum: $OUT/SHA256SUMS"
