#!/usr/bin/env bash
# Build a Kali amd64 offline bundle from the currently working Emacs 30.2 setup.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
B="$WORK/bundle"
mkdir -p "$OUT" "$B"/{config,elpa,site-lisp,apt-debs,gnupg}
EMACS_BIN="${EMACS_BIN:-emacs}"
VERSION="$("$EMACS_BIN" --version | sed -n '1s/^GNU Emacs //p')"
[[ "$VERSION" == 30.2 ]] || { echo "Expected Emacs 30.2, got $VERSION"; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 supported"; exit 1; }
command -v rsync >/dev/null
command -v apt-rdepends >/dev/null || sudo apt-get install -y apt-rdepends
command -v dpkg-query >/dev/null

cp -a "$ROOT/.emacs" "$ROOT/.emacs.custom.el" "$ROOT/.emacs.local" "$ROOT/.emacs.rc" "$ROOT/.emacs.snippets" "$B/config/"
[[ -d "$HOME/.emacs.d/elpa" ]] && rsync -a --exclude='gnupg/private-keys-v1.d' "$HOME/.emacs.d/elpa/" "$B/elpa/"
[[ -d "$HOME/.emacs.d/site-lisp" ]] && rsync -a "$HOME/.emacs.d/site-lisp/" "$B/site-lisp/"
if [[ -d "$HOME/.emacs.d/elpa/gnupg" ]]; then
  rsync -a --exclude='private-keys-v1.d' "$HOME/.emacs.d/elpa/gnupg/" "$B/gnupg/"
fi

ROOT_PKGS=(emacs-gtk emacs-bin-common git curl ca-certificates astyle rsync)
dpkg-query -W -f='${binary:Package}\t${Version}\n' "${ROOT_PKGS[@]}" > "$B/system-packages.lock"

{
  echo "Emacs=$VERSION"
  echo "Architecture=$(dpkg --print-architecture)"
  echo "Kali=$(grep '^VERSION_ID=' /etc/os-release | cut -d= -f2- | tr -d '"')"
  echo "KaliCodename=$(grep '^VERSION_CODENAME=' /etc/os-release | cut -d= -f2-)"
  echo "Built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Note=Machine-specific Kali amd64 bundle. Test on a matching clean VM."
} > "$B/BUILD-INFO"

echo "[1/4] Resolve dependency closure for required Debian packages"
sudo apt-get update
sudo apt-get install -y apt-rdepends
mapfile -t DEPS < <(apt-rdepends "${ROOT_PKGS[@]}" 2>/dev/null | awk '/^[^ ]/ {print $1}' | sort -u)
echo "[2/4] Download exact candidate .deb files (including already-installed dependencies)"
for pkg in "${DEPS[@]}"; do
  ver="$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p' | head -n 1)"
  [[ -n "$ver" && "$ver" != "(none)" ]] || continue
  (cd "$B/apt-debs" && apt-get download "$pkg=$ver") || {
    echo "Failed to download dependency: $pkg=$ver"
    exit 1
  }
done

echo "[3/4] Record exact ELPA and source extension revisions"
find "$B/elpa" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort > "$B/elpa-packages.lock"
for name in helm-git-grep helm-cmd-t; do
  [[ -d "$B/site-lisp/$name/.git" ]] || { echo "Missing source extension $name"; exit 1; }
  git -C "$B/site-lisp/$name" rev-parse HEAD >> "$B/site-lisp-commits.lock"
done
# Keep public signing keyring files. Remove only private keys and auth credentials.
find "$B" -type d -name private-keys-v1.d -prune -exec rm -rf {} +
find "$B" -type f \( -name 'auth-source*' -o -name 'authinfo*' -o -name '.authinfo*' \) -delete

echo "[4/4] Create archive and checksum"
tar -C "$WORK" -czf "$OUT/tsoding-emacs30-kali-amd64.tar.gz" bundle
sha256sum "$OUT/tsoding-emacs30-kali-amd64.tar.gz" > "$OUT/SHA256SUMS"
echo "Offline bundle: $OUT/tsoding-emacs30-kali-amd64.tar.gz"
echo "Checksum: $OUT/SHA256SUMS"
