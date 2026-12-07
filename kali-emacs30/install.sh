#!/usr/bin/env bash
# Online installer for the tested Kali amd64 + GNU Emacs 30.2 GTK setup.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMACS_BIN="${EMACS_BIN:-/usr/bin/emacs}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/tsoding-emacs-backup-$STAMP"
LOG="$HOME/tsoding-emacs30-install-$STAMP.log"

[[ $EUID -ne 0 ]] || { echo "Run as a normal user, not root."; exit 1; }
command -v apt-get >/dev/null
. /etc/os-release
[[ "${ID:-}" == kali ]] || { echo "This installer targets Kali Linux."; exit 1; }
[[ "$(dpkg --print-architecture)" == amd64 ]] || { echo "Only amd64 is supported."; exit 1; }

for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  [[ -e "$ROOT/$item" ]] || { echo "Missing repository item: $ROOT/$item"; exit 1; }
done

mkdir -p "$BACKUP"
exec > >(tee -a "$LOG") 2>&1
trap 'rc=$?; trap - ERR; echo "[ERROR] exit=$rc log=$LOG" >&2; exit "$rc"' ERR

echo "[1/8] Refresh Kali package indexes"
sudo apt-get update

echo "[2/8] Install or verify GNU Emacs 30.2 GTK"
CANDIDATE="$(LC_ALL=C apt-cache policy emacs-gtk | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p')"
INSTALLED="$(dpkg-query -W -f='${Version}' emacs-gtk 2>/dev/null || true)"
if [[ "$INSTALLED" =~ 30\.2 ]]; then
  echo "Emacs GTK 30.2 already installed: $INSTALLED"
elif [[ "$CANDIDATE" =~ 30\.2 ]]; then
  echo "Installing Emacs GTK candidate: $CANDIDATE"
  sudo apt-get install -y emacs-gtk
else
  echo "Refusing to install another Emacs version. Installed=$INSTALLED Candidate=$CANDIDATE"
  exit 1
fi

echo "[3/8] Install helper tools"
sudo apt-get install -y git curl ca-certificates astyle rsync gnupg
VERSION="$("$EMACS_BIN" --version | sed -n '1s/^GNU Emacs //p')"
[[ "$VERSION" == 30.2 ]] || {
  echo "Expected $EMACS_BIN to be GNU Emacs 30.2, got: $VERSION"
  echo "If the correct binary is elsewhere, rerun with EMACS_BIN=/path/to/emacs."
  exit 1
}

echo "[4/8] Back up and deploy the original Tsoding configuration"
for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  dest="$HOME/$item"
  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$ROOT/$item")" ]]; then
    continue
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    mv "$dest" "$BACKUP/$item"
  fi
  ln -s "$ROOT/$item" "$dest"
done

echo "[5/8] Install pinned Helm extensions"
SITE="$HOME/.emacs.d/site-lisp"
mkdir -p "$SITE"
clone_pin() {
  local url="$1" dest="$2" rev="$3" origin=""
  if [[ -d "$dest/.git" ]]; then
    origin="$(git -C "$dest" remote get-url origin 2>/dev/null || true)"
    if [[ "$origin" != "$url" ]]; then
      mv "$dest" "$BACKUP/$(basename "$dest")-existing"
    fi
  elif [[ -e "$dest" ]]; then
    mv "$dest" "$BACKUP/$(basename "$dest")-existing"
  fi
  if [[ ! -d "$dest/.git" ]]; then
    git clone "$url" "$dest"
  fi
  git -C "$dest" fetch --depth 1 origin "$rev"
  git -C "$dest" checkout --detach "$rev"
}
clone_pin https://github.com/yasuyk/helm-git-grep.git "$SITE/helm-git-grep" 744cea07dba6e6a5effbdba83f1b786c78fd86d3
clone_pin https://github.com/emacs-helm/helm-cmd-t.git "$SITE/helm-cmd-t" 7fa3d4a9f7271512e54c5de999079b27c9eec6bf

python3 - "$SITE/helm-cmd-t/helm-cmd-t.el" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
old = "(require 'helm-config)"
if old in s:
    p.write_text(s.replace(old, "(require 'helm)", 1))
elif "(require 'helm)" not in s:
    raise SystemExit("Unrecognized helm-cmd-t dependency; refusing an unsafe patch.")
PY

echo "[6/8] Install the package set recorded by .emacs.custom.el"
BOOTSTRAP="$BACKUP/install-selected-packages.el"
cat > "$BOOTSTRAP" <<'ELISP'
(require 'package)
(setq package-check-signature t)
(add-to-list 'package-archives
             '("melpa" . "https://mirrors.tuna.tsinghua.edu.cn/elpa/melpa/") t)
(package-initialize)
(load-file (expand-file-name ".emacs.custom.el" (getenv "HOME")))
(unless (boundp 'package-selected-packages)
  (error "package-selected-packages was not loaded from .emacs.custom.el"))
(package-refresh-contents)
(let ((skip '(love-minor-mode helm-git-grep helm-cmd-t))
      (failures nil))
  (dolist (pkg package-selected-packages)
    (unless (or (package-installed-p pkg) (memq pkg skip))
      (condition-case err
          (package-install pkg)
        (error
         (push (cons pkg (error-message-string err)) failures)))))
  (if failures
      (progn
        (dolist (item (reverse failures))
          (message "PACKAGE_INSTALL_FAILED %s: %s" (car item) (cdr item)))
        (error "Some required selected packages could not be installed"))
    (princ "TSODING_SELECTED_PACKAGES_OK\n")))
ELISP
"$EMACS_BIN" --batch -Q -l "$BOOTSTRAP"

echo "[7/8] Verify full configuration and Helm extensions"
EMACS="$EMACS_BIN" bash "$ROOT/kali-emacs30/verify.sh"

echo "[8/8] Finished"
echo "GNU Emacs: $VERSION"
echo "Backup: $BACKUP"
echo "Log: $LOG"
echo "Launch the graphical editor with: $EMACS_BIN"
