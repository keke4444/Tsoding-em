#!/usr/bin/env bash
# Build a machine-specific offline bundle from the working Kali Emacs 30.2 host.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
B="$WORK/bundle"
mkdir -p "$OUT" "$B"/{config,elpa,site-lisp,apt-debs}
chmod 755 "$WORK" "$B" "$B/apt-debs"

EMACS_BIN="${EMACS_BIN:-/usr/bin/emacs}"
VERSION="$("$EMACS_BIN" --version | sed -n '1s/^GNU Emacs //p')"
[[ "$VERSION" == 30.2 ]] || { echo "Expected Emacs 30.2, got $VERSION"; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 is supported."; exit 1; }
command -v rsync >/dev/null
command -v dpkg-query >/dev/null
command -v apt-get >/dev/null

ROOT_PKGS=(emacs-gtk emacs-bin-common git curl ca-certificates astyle rsync)
for pkg in "${ROOT_PKGS[@]}"; do
  dpkg-query -W "$pkg" >/dev/null 2>&1 || { echo "Required package is not installed: $pkg"; exit 1; }
done
EMACS_PKG_VERSION="$(dpkg-query -W -f='${Version}' emacs-gtk)"
[[ "$EMACS_PKG_VERSION" == *30.2* ]] || { echo "emacs-gtk package is not version 30.2: $EMACS_PKG_VERSION"; exit 1; }

cp -a "$ROOT/.emacs" "$ROOT/.emacs.custom.el" "$ROOT/.emacs.local" "$ROOT/.emacs.rc" "$ROOT/.emacs.snippets" "$B/config/"
cp -a "$ROOT/kali-emacs30/install-offline.sh" "$B/install-offline.sh"
cp -a "$ROOT/kali-emacs30/verify.sh" "$B/verify.sh"

[[ -d "$HOME/.emacs.d/elpa" ]] || { echo "No ELPA directory found at ~/.emacs.d/elpa"; exit 1; }
[[ -d "$HOME/.emacs.d/site-lisp/helm-git-grep/.git" ]] || { echo "helm-git-grep source is missing; run install.sh first."; exit 1; }
[[ -d "$HOME/.emacs.d/site-lisp/helm-cmd-t/.git" ]] || { echo "helm-cmd-t source is missing; run install.sh first."; exit 1; }

rsync -a --exclude='gnupg/private-keys-v1.d' "$HOME/.emacs.d/elpa/" "$B/elpa/"
rsync -a "$HOME/.emacs.d/site-lisp/" "$B/site-lisp/"

ROOT_PKGS_LOCK="$B/system-packages.lock"
dpkg-query -W -f='${binary:Package}\t${Version}\n' "${ROOT_PKGS[@]}" > "$ROOT_PKGS_LOCK"

{
  echo "Emacs=$VERSION"
  echo "EmacsPackage=$EMACS_PKG_VERSION"
  echo "Architecture=$(dpkg --print-architecture)"
  echo "KaliCodename=$(grep '^VERSION_CODENAME=' /etc/os-release | cut -d= -f2-)"
  echo "KaliVersion=$(grep '^VERSION_ID=' /etc/os-release | cut -d= -f2- | tr -d '"')"
  echo "Built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Note=Machine-specific Kali amd64 bundle. Match the source Kali package snapshot."
} > "$B/BUILD-INFO"

echo "[1/4] Resolve the Debian dependency closure"
if ! command -v apt-rdepends >/dev/null; then
  sudo apt-get update
  sudo apt-get install -y apt-rdepends
fi
sudo apt-get update
mapfile -t DEPS < <(apt-rdepends "${ROOT_PKGS[@]}" 2>/dev/null | awk '/^[^ ]/ {print $1}' | sort -u)
(("${#DEPS[@]}" > 0)) || { echo "apt-rdepends returned no dependencies."; exit 1; }

echo "[2/4] Download dependency packages"
for pkg in "${DEPS[@]}"; do
  installed="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)"
  candidate="$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p' | head -n 1)"
  if [[ -n "$installed" ]]; then
    version="$installed"
  elif [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
    version="$candidate"
  else
    continue
  fi

  if (cd "$B/apt-debs" && apt-get download "$pkg=$version"); then
    continue
  fi

  cached=""
  for deb in /var/cache/apt/archives/*.deb; do
    [[ -f "$deb" ]] || continue
    deb_pkg="$(dpkg-deb -f "$deb" Package 2>/dev/null || true)"
    deb_ver="$(dpkg-deb -f "$deb" Version 2>/dev/null || true)"
    if [[ "$deb_pkg" == "$pkg" && "$deb_ver" == "$version" ]]; then
      cached="$deb"
      break
    fi
  done
  if [[ -n "$cached" ]]; then
    cp -n "$cached" "$B/apt-debs/"
  else
    echo "Could not obtain exact dependency package: $pkg=$version"
    echo "The source APT repositories/cache do not contain the installed version."
    echo "Use a matching Kali snapshot or restore the package source, then rebuild."
    exit 1
  fi
done

echo "[3/4] Record package and extension manifests; remove private material"
find "$B/elpa" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort > "$B/elpa-packages.lock"
: > "$B/site-lisp-commits.lock"
for name in helm-git-grep helm-cmd-t; do
  git -C "$B/site-lisp/$name" rev-parse HEAD >> "$B/site-lisp-commits.lock"
  rm -rf "$B/site-lisp/$name/.git"
done
find "$B" -type d -name private-keys-v1.d -prune -exec rm -rf {} +
find "$B" -type f \( -name 'auth-source*' -o -name 'authinfo*' -o -name '.authinfo*' \) -delete
for deb in "$B"/apt-debs/*.deb; do
  dpkg-deb -f "$deb" Package Version Architecture
 done > "$B/debian-packages.lock"
( cd "$B/apt-debs" && sha256sum ./*.deb ) > "$B/debian-packages.sha256"

echo "[4/4] Create archive and checksum"
tar -C "$WORK" -czf "$OUT/tsoding-emacs30-kali-amd64.tar.gz" bundle
sha256sum "$OUT/tsoding-emacs30-kali-amd64.tar.gz" > "$OUT/SHA256SUMS"
echo "Offline bundle: $OUT/tsoding-emacs30-kali-amd64.tar.gz"
echo "Checksum: $OUT/SHA256SUMS"
