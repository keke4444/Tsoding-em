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
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [[ -e "$HOME/$item" || -L "$HOME/$item" ]]; then cp -a "$HOME/$item" "$BACKUP/"; fi
done
if compgen -G "$B/apt-debs/*.deb" >/dev/null; then
  sudo dpkg -i "$B"/apt-debs/*.deb || {
    echo "dpkg reports unresolved dependencies; do not use apt -f install offline."
    echo "Rebuild the bundle from a matching Kali snapshot with the full dependency closure."
    exit 1
  }
fi
# rsync is included in the .deb dependency closure above.
command -v rsync >/dev/null || { echo "rsync is missing from the offline dependency set."; exit 1; }
mkdir -p "$HOME/.emacs.d/elpa" "$HOME/.emacs.d/site-lisp"
rsync -a "$B/elpa/" "$HOME/.emacs.d/elpa/"
rsync -a "$B/site-lisp/" "$HOME/.emacs.d/site-lisp/"
mkdir -p "$HOME/.emacs.d/elpa/gnupg"
rsync -a "$B/gnupg/" "$HOME/.emacs.d/elpa/gnupg/"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  dest="$HOME/$item"
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Existing destination: $dest. Backup: $BACKUP. Move it aside and rerun."
    exit 1
  fi
  cp -a "$B/config/$item" "$dest"
done
emacs --batch -Q -l "$HOME/.emacs" --eval '(princ "TSODING_EMACS30_INIT_OK\\n")'
echo "Offline restore completed. Backup: $BACKUP"
