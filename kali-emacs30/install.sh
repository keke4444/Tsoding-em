#!/usr/bin/env bash
# Online installer for the tested Kali GNU Emacs 30.2 GTK + Tsoding setup.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMACS_BIN="${EMACS_BIN:-emacs}"
BACKUP="$HOME/tsoding-emacs-backup-$(date +%Y%m%d-%H%M%S)"
LOG="$HOME/tsoding-emacs30-install-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$BACKUP"
exec > >(tee -a "$LOG") 2>&1
trap 'rc=$?; trap - ERR; echo "[ERROR] exit=$rc log=$LOG" >&2; exit "$rc"' ERR

[[ $EUID -ne 0 ]] || { echo "Run as normal user, not root."; exit 1; }
command -v apt-get >/dev/null
. /etc/os-release
[[ "${ID:-}" == kali ]] || { echo "This installer targets Kali Linux."; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 is currently documented."; exit 1; }

echo "[1/7] Refresh APT indexes"
sudo apt-get update

echo "[2/7] Install Emacs GTK and required system tools"
sudo apt-get install -y emacs-gtk git curl ca-certificates astyle

CANDIDATE="$(LC_ALL=C apt-cache policy emacs-gtk | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p')"
INSTALLED="$(dpkg-query -W -f='${Version}' emacs-gtk 2>/dev/null || true)"
if [[ ! "$INSTALLED" =~ 30\.2 && ! "$CANDIDATE" =~ 30\.2 ]]; then
  echo "Emacs 30.2 is neither installed nor available from the configured Kali repositories."
  echo "Installed=$INSTALLED Candidate=$CANDIDATE"
  exit 1
fi
if [[ ! "$INSTALLED" =~ 30\.2 ]]; then
  echo "APT candidate is not 30.2; refusing to silently install another major version."
  exit 1
fi
"$EMACS_BIN" --version | sed -n '1,2p'

echo "[3/7] Back up existing Emacs configuration"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [[ -e "$HOME/$item" || -L "$HOME/$item" ]]; then cp -a "$HOME/$item" "$BACKUP/"; fi
done
if [[ -d "$HOME/.emacs.d/elpa/gnupg" ]]; then
  mkdir -p "$BACKUP/elpa"
  cp -a "$HOME/.emacs.d/elpa/gnupg" "$BACKUP/elpa/"
fi

echo "[4/7] Deploy only the Emacs files from this repository"
cd "$ROOT"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  [[ -e "$ROOT/$item" ]] || { echo "Missing repository item: $item"; exit 1; }
  dest="$HOME/$item"
  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$ROOT/$item")" ]]; then
    continue
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Destination exists and is not the intended symlink: $dest"
    echo "Backed-up copy is in $BACKUP. Move the destination aside manually, then rerun."
    exit 1
  fi
  ln -s "$ROOT/$item" "$dest"
done

echo "[5/7] Configure package archive and signature verification"
python3 - "$HOME/.emacs.rc/rc.el" <<'PY'
from pathlib import Path
import re, sys
p=Path(sys.argv[1]); s=p.read_text()
s=re.sub(r'\(add-to-list \'package-archives\s+\'\("melpa" \. ")[^"]+("/\) t\)',
         r'\1https://mirrors.tuna.tsinghua.edu.cn/elpa/melpa\2 t)', s, count=1)
if "mirrors.tuna.tsinghua.edu.cn/elpa/melpa/" not in s:
    s='(setq package-check-signature t)\n'+s
else:
    s=re.sub(r'\(setq package-check-signature nil\)', '(setq package-check-signature t)', s)
p.write_text(s)
PY

echo "[6/7] Install the two additional Helm extensions at tested upstream revisions"
SITE="$HOME/.emacs.d/site-lisp"
mkdir -p "$SITE"
clone_or_pin() {
  url="$1"; dest="$2"; rev="$3"
  if [[ -d "$dest/.git" ]]; then
    git -C "$dest" fetch --depth 1 origin "$rev"
    git -C "$dest" checkout --detach "$rev"
  elif [[ ! -e "$dest" ]]; then
    git clone "$url" "$dest"
    git -C "$dest" fetch --depth 1 origin "$rev"
    git -C "$dest" checkout --detach "$rev"
  else
    echo "Refusing to overwrite non-git directory: $dest"; exit 1
  fi
}
clone_or_pin https://github.com/yasuyk/helm-git-grep.git "$SITE/helm-git-grep" 744cea07dba6e6a5effbdba83f1b786c78fd86d3
clone_or_pin https://github.com/emacs-helm/helm-cmd-t.git "$SITE/helm-cmd-t" 7fa3d4a9f7271512e54c5de999079b27c9eec6bf
python3 - "$SITE/helm-cmd-t/helm-cmd-t.el" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
old="(require 'helm-config)"
if old in s:
    s=s.replace(old, "(require 'helm)", 1); p.write_text(s)
elif "(require 'helm)" not in s:
    raise SystemExit("helm-cmd-t upstream dependency line was not recognized")
PY
mkdir -p "$HOME/.emacs.d"
EARLY="$HOME/.emacs.d/early-init.el"
MARKER="TSODING-HELM-EXTRAS-BEGIN"
if ! grep -Fq "$MARKER" "$EARLY" 2>/dev/null; then
  [[ ! -e "$EARLY" ]] || cp -a "$EARLY" "$BACKUP/early-init.el"
  cat >> "$EARLY" <<'ELISP'

;; TSODING-HELM-EXTRAS-BEGIN
(let ((site (expand-file-name "site-lisp" user-emacs-directory)))
  (add-to-list 'load-path (expand-file-name "helm-git-grep" site))
  (add-to-list 'load-path (expand-file-name "helm-cmd-t" site)))
(with-eval-after-load 'helm
  (require 'helm-git-grep)
  (require 'helm-cmd-t))
;; TSODING-HELM-EXTRAS-END
ELISP
fi

echo "[7/7] Verify full init and Helm extensions"
"$EMACS_BIN" --batch -Q -l "$HOME/.emacs" \
  --eval '(progn
    (add-to-list (quote load-path) (expand-file-name "site-lisp/helm-git-grep" user-emacs-directory))
    (add-to-list (quote load-path) (expand-file-name "site-lisp/helm-cmd-t" user-emacs-directory))
    (require (quote helm))
    (require (quote helm-git-grep))
    (require (quote helm-cmd-t))
    (princ "TSODING_EMACS30_INIT_OK\nHELM_GIT_GREP_OK\nHELM_CMD_T_OK\n"))'
echo "Installation finished. Backup: $BACKUP"
echo "Launch with: emacs"
