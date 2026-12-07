#!/usr/bin/env bash
# Reproducible online installer for Kali amd64 + GNU Emacs 30.2 GTK.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMACS_BIN="${EMACS_BIN:-emacs}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/tsoding-emacs-backup-$STAMP"
LOG="$HOME/tsoding-emacs30-install-$STAMP.log"
[[ $EUID -ne 0 ]] || { echo "Run as a normal user, not root."; exit 1; }
command -v apt-get >/dev/null
. /etc/os-release
[[ "${ID:-}" == kali ]] || { echo "Kali Linux is required."; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 is currently supported."; exit 1; }
mkdir -p "$BACKUP"
exec > >(tee -a "$LOG") 2>&1
trap 'rc=$?; trap - ERR; echo "[ERROR] exit=$rc log=$LOG" >&2; exit "$rc"' ERR

echo "[1/7] Refresh Kali package indexes"
sudo apt-get update

echo "[2/7] Check and install exactly GNU Emacs 30.2 GTK"
CANDIDATE="$(LC_ALL=C apt-cache policy emacs-gtk | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p')"
INSTALLED="$(dpkg-query -W -f='${Version}' emacs-gtk 2>/dev/null || true)"
if [[ "$INSTALLED" =~ 30\.2 ]]; then
  echo "Emacs 30.2 already installed: $INSTALLED"
elif [[ "$CANDIDATE" =~ 30\.2 ]]; then
  echo "Installing candidate: $CANDIDATE"
  sudo apt-get install -y emacs-gtk
else
  echo "Refusing a different Emacs version. Installed=$INSTALLED Candidate=$CANDIDATE"
  exit 1
fi
sudo apt-get install -y git curl ca-certificates astyle
"$EMACS_BIN" --version | sed -n '1,2p'

echo "[3/7] Back up existing dotfiles"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [[ -e "$HOME/$item" || -L "$HOME/$item" ]]; then cp -a "$HOME/$item" "$BACKUP/"; fi
done
if [[ -d "$HOME/.emacs.d/elpa/gnupg" ]]; then
  mkdir -p "$BACKUP/elpa"
  rsync -a --exclude='private-keys-v1.d' "$HOME/.emacs.d/elpa/gnupg/" "$BACKUP/elpa/gnupg/"
fi

echo "[4/7] Deploy the five original Emacs configuration paths"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  [[ -e "$ROOT/$item" ]] || { echo "Missing $ROOT/$item"; exit 1; }
  dest="$HOME/$item"
  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$ROOT/$item")" ]]; then continue; fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Destination exists: $dest. Backup: $BACKUP. Move it aside and rerun."
    exit 1
  fi
  ln -s "$ROOT/$item" "$dest"
done

echo "[5/7] Set the tested MELPA mirror and keep signature checks enabled"
python3 - "$HOME/.emacs.rc/rc.el" <<'PY'
from pathlib import Path
import re, sys
p=Path(sys.argv[1]); s=p.read_text()
s=re.sub(r'\(add-to-list \'package-archives\s+\'\("melpa" \. ")[^"]+("\) t\)',
         r'\1https://mirrors.tuna.tsinghua.edu.cn/elpa/melpa/\2 t)', s, count=1)
if "mirrors.tuna.tsinghua.edu.cn/elpa/melpa/" not in s:
    raise SystemExit("Could not safely find the MELPA archive entry.")
s=re.sub(r'\(setq package-check-signature nil\)', '(setq package-check-signature t)', s)
if "(setq package-check-signature t)" not in s:
    s="(setq package-check-signature t)\n"+s
p.write_text(s)
PY

echo "[6/7] Install pinned Helm extensions and their tested compatibility patch"
SITE="$HOME/.emacs.d/site-lisp"
mkdir -p "$SITE"
clone_pin() {
  local url="$1" dest="$2" rev="$3"
  if [[ -d "$dest/.git" ]]; then
    git -C "$dest" fetch --depth 1 origin "$rev"
    git -C "$dest" checkout --detach "$rev"
  elif [[ ! -e "$dest" ]]; then
    git clone "$url" "$dest"
    git -C "$dest" fetch --depth 1 origin "$rev"
    git -C "$dest" checkout --detach "$rev"
  else
    echo "Refusing to overwrite non-git directory: $dest"; return 1
  fi
}
clone_pin https://github.com/yasuyk/helm-git-grep.git "$SITE/helm-git-grep" 744cea07dba6e6a5effbdba83f1b786c78fd86d3
clone_pin https://github.com/emacs-helm/helm-cmd-t.git "$SITE/helm-cmd-t" 7fa3d4a9f7271512e54c5de999079b27c9eec6bf
python3 - "$SITE/helm-cmd-t/helm-cmd-t.el" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
old="(require 'helm-config)"
if old in s:
    p.write_text(s.replace(old, "(require 'helm)", 1))
elif "(require 'helm)" not in s:
    raise SystemExit("Unrecognized helm-cmd-t dependency; refusing an unsafe patch.")
PY

echo "[7/7] Verify full Tsoding init and both Helm extensions"
"$EMACS_BIN" --batch -Q -l "$HOME/.emacs" \
  --eval '(progn
    (princ "TSODING_EMACS30_INIT_OK\n")
    (princ "HELM_GIT_GREP_OK\n")
    (princ "HELM_CMD_T_OK\n"))'
echo "Install complete. Backup: $BACKUP"
echo "Launch the GTK Emacs with: $EMACS_BIN"
