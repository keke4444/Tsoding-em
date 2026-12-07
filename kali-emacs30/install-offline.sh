#!/usr/bin/env bash
# Install a locally built offline bundle. Run on matching Kali amd64.
set -Eeuo pipefail
ARCHIVE="${1:-}"
[[ -n "$ARCHIVE" && -f "$ARCHIVE" ]] || { echo "Usage: $0 tsoding-emacs30-kali-amd64.tar.gz"; exit 2; }
[[ $EUID -ne 0 ]] || { echo "Run as normal user; sudo is used only for dpkg."; exit 1; }
WORK="$(mktemp -d)"
BACKUP="$HOME/tsoding-emacs-offline-backup-$(date +%Y%m%d-%H%M%S)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$BACKUP"
tar -xzf "$ARCHIVE" -C "$WORK"
B="$WORK/bundle"
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Architecture mismatch"; exit 1; }
grep -qx 'Emacs=30.2' "$B/BUILD-INFO" || { echo "Bundle is not Emacs 30.2"; exit 1; }
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [[ -e "$HOME/$item" || -L "$HOME/$item" ]]; then cp -a "$HOME/$item" "$BACKUP/"; fi
done
if compgen -G "$B/apt-debs/*.deb" >/dev/null; then
  sudo dpkg -i "$B"/apt-debs/*.deb || {
    echo "dpkg reports missing dependencies. This bundle may not match this Kali snapshot."
    exit 1
  }
fi
mkdir -p "$HOME/.emacs.d"
rsync -a "$B/elpa/" "$HOME/.emacs.d/elpa/"
rsync -a "$B/site-lisp/" "$HOME/.emacs.d/site-lisp/"
mkdir -p "$HOME/.emacs.d/elpa/gnupg"
rsync -a "$B/gnupg/" "$HOME/.emacs.d/elpa/gnupg/"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  dest="$HOME/$item"
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Existing destination: $dest. Backup is $BACKUP; move it aside and rerun."
    exit 1
  fi
  cp -a "$B/config/$item" "$dest"
done
echo "Offline files restored. Verify with: emacs --batch -Q -l ~/.emacs"
