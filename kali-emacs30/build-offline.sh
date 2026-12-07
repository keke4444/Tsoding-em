#!/usr/bin/env bash
# Build a machine-specific offline bundle from the working Kali Emacs 30.2 host.
# Use APT to select compatible dependency sets for the baseline and source system.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
B="$WORK/bundle"
mkdir -p "$B"/{config,elpa,site-lisp,apt-debs,gnupg}
chmod 755 "$WORK" "$B" "$B/apt-debs"

EMACS_BIN="${EMACS_BIN:-/usr/bin/emacs}"
VERSION="$("$EMACS_BIN" --version | sed -n '1s/^GNU Emacs //p')"
[[ "$VERSION" == 30.2 ]] || { echo "Expected Emacs 30.2, got $VERSION"; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 is supported."; exit 1; }
for cmd in rsync dpkg-query apt-get dpkg-deb dpkg-scanpackages; do
  command -v "$cmd" >/dev/null || { echo "Missing command: $cmd"; exit 1; }
done

ROOT_PKGS=(emacs-gtk emacs-bin-common git curl ca-certificates astyle rsync gnupg)
for pkg in "${ROOT_PKGS[@]}"; do
  dpkg-query -W "$pkg" >/dev/null 2>&1 || { echo "Required package is not installed: $pkg"; exit 1; }
done
EMACS_PKG_VERSION="$(dpkg-query -W -f='${Version}' emacs-gtk)"
[[ "$EMACS_PKG_VERSION" == *30.2* ]] || { echo "emacs-gtk package is not version 30.2: $EMACS_PKG_VERSION"; exit 1; }

for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  [[ -e "$ROOT/$item" ]] || { echo "Missing repository configuration: $ROOT/$item"; exit 1; }
done
cp -a "$ROOT/.emacs" "$ROOT/.emacs.custom.el" "$ROOT/.emacs.local" "$ROOT/.emacs.rc" "$ROOT/.emacs.snippets" "$B/config/"
cp -a "$ROOT/kali-emacs30/install-offline.sh" "$B/install-offline.sh"
cp -a "$ROOT/kali-emacs30/verify.sh" "$B/verify.sh"

[[ -d "$HOME/.emacs.d/elpa" ]] || { echo "No ELPA directory found at ~/.emacs.d/elpa"; exit 1; }
[[ -d "$HOME/.emacs.d/elpa/gnupg" ]] || { echo "ELPA GnuPG keyring missing at ~/.emacs.d/elpa/gnupg"; exit 1; }
[[ -d "$HOME/.emacs.d/site-lisp/helm-git-grep/.git" ]] || { echo "helm-git-grep source is missing; run install.sh first."; exit 1; }
[[ -d "$HOME/.emacs.d/site-lisp/helm-cmd-t/.git" ]] || { echo "helm-cmd-t source is missing; run install.sh first."; exit 1; }

# Copy installed ELPA packages, public GPG data and site-lisp extensions.
# Never package private GPG keys, agent sockets, random seeds or authentication files.
rsync -a --exclude='gnupg/private-keys-v1.d/***' --exclude='gnupg/S.gpg-agent*' --exclude='gnupg/random_seed' "$HOME/.emacs.d/elpa/" "$B/elpa/"
rsync -a --exclude='private-keys-v1.d/***' --exclude='S.gpg-agent*' --exclude='random_seed' "$HOME/.emacs.d/elpa/gnupg/" "$B/gnupg/"
rsync -a "$HOME/.emacs.d/site-lisp/" "$B/site-lisp/"

dpkg-query -W -f='${binary:Package}\t${Version}\n' "${ROOT_PKGS[@]}" > "$B/system-packages.lock"
{
  echo "Emacs=$VERSION"
  echo "EmacsPackage=$EMACS_PKG_VERSION"
  echo "Architecture=$(dpkg --print-architecture)"
  echo "KaliCodename=$(grep '^VERSION_CODENAME=' /etc/os-release | cut -d= -f2-)"
  echo "KaliVersion=$(grep '^VERSION_ID=' /etc/os-release | cut -d= -f2- | tr -d '"')"
  echo "DebianVersion=$(cat /etc/debian_version 2>/dev/null || true)"
  echo "Built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "PackageSelection=APT candidate versions from the source Kali index"
  echo "Note=Machine-specific Kali amd64 bundle. Test on a clean matching Kali VM before relying on it."
} > "$B/BUILD-INFO"

echo "[1/4] Resolve the Debian dependency closure"
sudo apt-get update
apt_options=(--simulate --no-install-recommends --no-remove)
plan_roots=("emacs-gtk=$EMACS_PKG_VERSION" "emacs-bin-common=$EMACS_PKG_VERSION" "${ROOT_PKGS[@]:2}")
LC_ALL=C apt-get "${apt_options[@]}" -o Dir::State::status=/dev/null install "${plan_roots[@]}" > "$WORK/baseline-plan"
LC_ALL=C apt-get "${apt_options[@]}" install "${plan_roots[@]}" > "$WORK/source-plan"

awk '/^Inst / {
  version = $3
  if (version ~ /^\[/) version = $4
  sub(/^\(/, "", version)
  print $2 "=" version
}' "$WORK/baseline-plan" "$WORK/source-plan" | sort -u > "$WORK/package-specs"

echo "[2/4] Download APT-selected versions"
( cd "$B/apt-debs" && xargs -r -n 24 apt-get -o Acquire::Retries=2 download < "$WORK/package-specs" )
( cd "$B" && dpkg-scanpackages --multiversion apt-debs /dev/null > Packages )

shopt -s nullglob
DEB_FILES=("$B"/apt-debs/*.deb)
(("${#DEB_FILES[@]}" > 0)) || { echo "No .deb files were downloaded."; exit 1; }

echo "[3/4] Record package and extension manifests; remove private material"
find "$B/elpa" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort > "$B/elpa-packages.lock"
: > "$B/site-lisp-commits.lock"
for name in helm-git-grep helm-cmd-t; do
  git -C "$B/site-lisp/$name" rev-parse HEAD >> "$B/site-lisp-commits.lock"
  rm -rf "$B/site-lisp/$name/.git"
done
find "$B" -type d -name private-keys-v1.d -prune -exec rm -rf {} +
find "$B" -type f \( -name 'auth-source*' -o -name 'authinfo*' -o -name '.authinfo*' -o -name 'random_seed' \) -delete
for deb in "${DEB_FILES[@]}"; do
  dpkg-deb -f "$deb" Package Version Architecture
done > "$B/debian-packages.lock"
( cd "$B/apt-debs" && sha256sum ./*.deb ) > "$B/debian-packages.sha256"

echo "[4/4] Create archive and checksum"
tar -C "$WORK" -czf "$OUT/tsoding-emacs30-kali-amd64.tar.gz" bundle
( cd "$OUT" && sha256sum tsoding-emacs30-kali-amd64.tar.gz > SHA256SUMS )
echo "Offline bundle: $OUT/tsoding-emacs30-kali-amd64.tar.gz"
echo "Checksum: $OUT/SHA256SUMS"
echo "Debian packages included: ${#DEB_FILES[@]}"
