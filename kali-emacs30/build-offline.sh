#!/usr/bin/env bash
# Build a machine-specific offline bundle from the working Kali Emacs 30.2 host.
# Resolve current Kali candidates and materialize providers for virtual dependencies.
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
for cmd in rsync dpkg-query apt-get dpkg-deb apt-cache; do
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
if ! command -v apt-rdepends >/dev/null; then
  sudo apt-get update
  sudo apt-get install -y apt-rdepends
fi
sudo apt-get update

apt_candidate() {
  LC_ALL=C apt-cache policy "$1" 2>/dev/null |
    awk '$1 == "Candidate:" { print $2; exit }'
}
installed_version() {
  dpkg-query -W -f='${Version}' "$1" 2>/dev/null || true
}
installed_status() {
  dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null || true
}
virtual_providers() {
  apt-cache showpkg "$1" 2>/dev/null |
    awk '/^Reverse Provides:/ { in_providers=1; next }
         in_providers && NF { print $1 }'
}
choose_provider() {
  local virtual="$1" provider status candidate
  local -a providers=()
  mapfile -t providers < <(virtual_providers "$virtual")

  # Prefer a provider already installed on this machine, then a provider
  # available from the current APT repositories.
  for provider in "${providers[@]}"; do
    status="$(installed_status "$provider")"
    if [[ "$status" == ii* ]]; then
      printf '%s\n' "$provider"
      return 0
    fi
  done
  for provider in "${providers[@]}"; do
    candidate="$(apt_candidate "$provider")"
    if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
      printf '%s\n' "$provider"
      return 0
    fi
  done
  return 1
}

# apt-rdepends lists virtual dependency names as well as real packages.
# Resolve each virtual name to one real provider and add that provider as a
# root, then recalculate the closure so the provider's own dependencies are
# included. Repeat until no new provider roots are discovered.
declare -A ROOT_SET=()
declare -A VIRTUAL_PROVIDER=()
for pkg in "${ROOT_PKGS[@]}"; do ROOT_SET["$pkg"]=1; done

while :; do
  ROOTS=("${!ROOT_SET[@]}")
  mapfile -t DEPS < <(apt-rdepends "${ROOTS[@]}" 2>/dev/null | awk '!/^ / && NF {print $1}' | sort -u)
  NEW_PROVIDER=0
  UNRESOLVED=()

  for pkg in "${DEPS[@]}"; do
    candidate="$(apt_candidate "$pkg")"
    installed="$(installed_version "$pkg")"
    if [[ ( -n "$candidate" && "$candidate" != "(none)" ) || -n "$installed" ]]; then
      continue
    fi
    if [[ -n "${VIRTUAL_PROVIDER[$pkg]:-}" ]]; then
      continue
    fi

    provider="$(choose_provider "$pkg" || true)"
    if [[ -n "$provider" ]]; then
      VIRTUAL_PROVIDER["$pkg"]="$provider"
      echo "  Resolved virtual dependency: $pkg -> $provider"
      if [[ -z "${ROOT_SET[$provider]:-}" ]]; then
        ROOT_SET["$provider"]=1
        NEW_PROVIDER=1
      fi
    else
      UNRESOLVED+=("$pkg")
    fi
  done

  if (( NEW_PROVIDER )); then
    continue
  fi
  if (("${#UNRESOLVED[@]}" > 0)); then
    printf 'Unresolved virtual/dependency names:\n' >&2
    printf '  %s\n' "${UNRESOLVED[@]}" >&2
    echo "Cannot create a complete offline dependency set; stopping." >&2
    exit 1
  fi
  break
done

# Recalculate once using the final root set, including all selected providers.
ROOTS=("${!ROOT_SET[@]}")
mapfile -t DEPS < <(apt-rdepends "${ROOTS[@]}" 2>/dev/null | awk '!/^ / && NF {print $1}' | sort -u)

echo "[2/4] Download current candidate versions for all real dependencies"
MISSING="$B/missing-packages.log"
: > "$MISSING"

find_cached_deb() {
  local package="$1" version="$2" wanted_arch="$3"
  local deb deb_pkg deb_ver deb_arch base_package
  base_package="${package%%:*}"
  for deb in /var/cache/apt/archives/*.deb; do
    [[ -f "$deb" ]] || continue
    deb_pkg="$(dpkg-deb -f "$deb" Package 2>/dev/null || true)"
    deb_ver="$(dpkg-deb -f "$deb" Version 2>/dev/null || true)"
    deb_arch="$(dpkg-deb -f "$deb" Architecture 2>/dev/null || true)"
    if [[ "$deb_pkg" == "$base_package" && "$deb_ver" == "$version" &&
          ( -z "$wanted_arch" || "$deb_arch" == "$wanted_arch" || "$deb_arch" == all ) ]]; then
      printf '%s\n' "$deb"
      return 0
    fi
  done
  return 1
}

TOTAL="${#DEPS[@]}"
COUNT=0
for pkg in "${DEPS[@]}"; do
  COUNT=$((COUNT + 1))
  # Virtual names are represented by the real provider package added above.
  if [[ -n "${VIRTUAL_PROVIDER[$pkg]:-}" ]]; then
    continue
  fi

  candidate="$(apt_candidate "$pkg")"
  installed="$(installed_version "$pkg")"
  wanted_arch=""
  [[ "$pkg" != *:* ]] || wanted_arch="${pkg##*:}"

  if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
    version="$candidate"
    version_source="APT candidate"
  elif [[ -n "$installed" ]]; then
    version="$installed"
    version_source="installed version (no APT candidate)"
  else
    echo "No APT candidate or installed version for real package: $pkg" | tee -a "$MISSING"
    continue
  fi

  printf '[%d/%d] %s=%s (%s)\n' "$COUNT" "$TOTAL" "$pkg" "$version" "$version_source"
  DOWNLOAD_LOG="$WORK/apt-download.log"
  if (cd "$B/apt-debs" && apt-get download "$pkg=$version" >"$DOWNLOAD_LOG" 2>&1); then
    continue
  fi

  cached="$(find_cached_deb "$pkg" "$version" "$wanted_arch" || true)"
  if [[ -n "$cached" ]]; then
    cp -n "$cached" "$B/apt-debs/"
    continue
  fi

  cat "$DOWNLOAD_LOG" >&2
  echo "Could not obtain dependency package: $pkg=$version ($version_source)" | tee -a "$MISSING"
done

if [[ -s "$MISSING" ]]; then
  echo
  cat "$MISSING"
  echo "No offline archive was created. Check the APT mirror or build against a matching Kali snapshot."
  exit 1
fi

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
sha256sum "$OUT/tsoding-emacs30-kali-amd64.tar.gz" > "$OUT/SHA256SUMS"
echo "Offline bundle: $OUT/tsoding-emacs30-kali-amd64.tar.gz"
echo "Checksum: $OUT/SHA256SUMS"
echo "Debian packages included: ${#DEB_FILES[@]}"
