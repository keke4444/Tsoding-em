#!/usr/bin/env bash
# Restore a machine-specific Kali amd64 Emacs 30.2 offline bundle.
set -Eeuo pipefail
ARCHIVE="${1:-}"
[[ -n "$ARCHIVE" && -f "$ARCHIVE" ]] || { echo "Usage: $0 bundle.tar.gz"; exit 2; }
[[ $EUID -ne 0 ]] || { echo "Run as normal user."; exit 1; }
WORK="$(mktemp -d)"
BACKUP="$HOME/tsoding-emacs-offline-backup-$(date +%Y%m%d-%H%M%S)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$BACKUP"
tar -xzf "$ARCHIVE" -C "$WORK"
B="$WORK/bundle"
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Architecture mismatch"; exit 1; }
grep -qx 'Emacs=30.2' "$B/BUILD-INFO" || { echo "Bundle is not Emacs 30.2"; exit 1; }
CURRENT_KALI="$(grep '^VERSION_CODENAME=' /etc/os-release | cut -d= -f2-)"
BUNDLE_KALI="$(sed -n 's/^KaliCodename=//p' "$B/BUILD-INFO")"
[[ -z "$BUNDLE_KALI" || "$CURRENT_KALI" == "$BUNDLE_KALI" ]] || {
  echo "Kali release mismatch: bundle=$BUNDLE_KALI target=$CURRENT_KALI"; exit 1;
}
[[ -d "$B/gnupg" ]] || { echo "Bundle is missing the public ELPA GPG keyring."; exit 1; }
[[ -f "$B/debian-packages.sha256" ]] || { echo "Bundle is missing the Debian package checksums."; exit 1; }
(
  cd "$B/apt-debs"
  sha256sum -c ../debian-packages.sha256
)
shopt -s nullglob
DEBS=("$B"/apt-debs/*.deb)
(("${#DEBS[@]}" > 0)) || { echo "Bundle contains no Debian packages."; exit 1; }

# Refuse conflicts before changing the system; preserve existing files in backup.
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [[ -e "$HOME/$item" || -L "$HOME/$item" ]]; then
    cp -a "$HOME/$item" "$BACKUP/"
    echo "Existing destination: $HOME/$item. Backup created at $BACKUP."
    echo "Move the existing file/directory aside, then rerun the installer."
    exit 1
  fi
done

echo "[1/3] Simulate installation using local packages only"
sudo apt-get --no-download --simulate install -y "${DEBS[@]}"

echo "[2/3] Install the complete local Debian package set (network downloads disabled)"
sudo apt-get --no-download install -y "${DEBS[@]}"

echo "[3/3] Restore Emacs configuration, ELPA packages and public GPG keyring"
command -v rsync >/dev/null || { echo "rsync is missing from the offline dependency set."; exit 1; }
mkdir -p "$HOME/.emacs.d/elpa" "$HOME/.emacs.d/site-lisp" "$HOME/.emacs.d/elpa/gnupg"
rsync -a "$B/elpa/" "$HOME/.emacs.d/elpa/"
rsync -a "$B/site-lisp/" "$HOME/.emacs.d/site-lisp/"
rsync -a "$B/gnupg/" "$HOME/.emacs.d/elpa/gnupg/"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  cp -a "$B/config/$item" "$HOME/$item"
done

emacs --batch -Q -l "$HOME/.emacs" --eval '(princ "TSODING_EMACS30_INIT_OK\\n")'
echo "Offline restore completed. Backup: $BACKUP"
