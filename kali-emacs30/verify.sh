#!/usr/bin/env bash
set -Eeuo pipefail
EMACS="${EMACS:-emacs}"
"$EMACS" --version | sed -n '1,2p'
"$EMACS" --batch -Q -l "$HOME/.emacs" \
  --eval '(progn
    (add-to-list (quote load-path) (expand-file-name "site-lisp/helm-git-grep" user-emacs-directory))
    (add-to-list (quote load-path) (expand-file-name "site-lisp/helm-cmd-t" user-emacs-directory))
    (require (quote helm))
    (require (quote helm-git-grep))
    (require (quote helm-cmd-t))
    (princ "TSODING_EMACS30_INIT_OK\nHELM_GIT_GREP_OK\nHELM_CMD_T_OK\n"))'
