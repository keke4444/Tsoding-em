# Tsoding Emacs 30.2 for Kali Linux

This directory provides two delivery paths:

- **Online install:** clone this repository and run `install.sh`. It installs the Kali GTK Emacs package, deploys the original Emacs dotfiles, configures the tested Tsinghua MELPA mirror, installs the two extra Helm extensions at pinned upstream commits, applies the observed `helm-config` to `helm` compatibility adjustment, and verifies initialization.
- **Offline bundle:** on a working Kali amd64 machine, run `build-offline.sh`. It collects the configuration, installed ELPA package directories, site-lisp extensions, public GPG keyring data, system package version lock, and locally downloaded APT .deb files into a tarball. Transfer the tarball to a matching Kali machine and run `install-offline.sh`.

## Online deployment

```bash
git clone -b solution https://github.com/keke4444/Tsoding-em.git
cd Tsoding-em/kali-emacs30
bash install.sh
```

The installer is deliberately restricted to Kali amd64 and requires GNU Emacs 30.2 to be installed from the configured Kali repository. It does not run a full distribution upgrade. It backs up existing dotfiles and refuses to overwrite conflicting destinations.

## Build an offline archive

Run this on the machine whose working setup you want to capture:

```bash
bash build-offline.sh
```

Output:

- `dist/tsoding-emacs30-kali-amd64.tar.gz`
- `dist/SHA256SUMS`

Transfer both files to the destination machine. The archive includes a local APT repository containing the versions selected for the source system and a baseline installation. For reliable offline installation, the destination should use the same Kali release/snapshot and amd64 architecture.

## Install offline

```bash
sha256sum -c SHA256SUMS
tar -xOf tsoding-emacs30-kali-amd64.tar.gz bundle/install-offline.sh > install-offline.sh
bash install-offline.sh tsoding-emacs30-kali-amd64.tar.gz
```

The installer verifies the Debian package checksums and simulates the transaction. It then installs Emacs and its dependencies using only the bundled file-based APT repository. If the target has incompatible installed versions, APT stops before the installation.

## Verify

```bash
bash verify.sh
```

Expected markers:

```text
TSODING_EMACS30_INIT_OK
HELM_GIT_GREP_OK
HELM_CMD_T_OK
```

## Important scope and privacy

- The offline archive is **machine-specific**, not a universal portable Emacs binary.
- The bundle records the package versions and copies installed ELPA/site-lisp files. The bundled package versions depend on the source machine's APT indexes; inspect the generated archive and test it on a clean matching VM before relying on it.
- Only public GPG keyring data is copied. GPG private keys, auth-source files, tokens, cookies, and personal Emacs state are excluded.
- The online installer pins `helm-git-grep` to `744cea07dba6e6a5effbdba83f1b786c78fd86d3` and `helm-cmd-t` to `7fa3d4a9f7271512e54c5de999079b27c9eec6bf`. The latter receives the compatibility change `(require 'helm-config)` → `(require 'helm)`, matching the tested local repair.
- The current known ELPA package omissions are `love-minor-mode`, `helm-git-grep`, and `helm-cmd-t` from the original package archive lookup. The two Helm extensions are installed separately from source. `love-minor-mode` remains optional and is not silently represented as installed.
- The package count on the original machine was 45 newly installed and 6 already present; the precise set may change if upstream archives change. The offline builder records the actual installed directories on the machine where it runs.

## Troubleshooting

If initialization fails, preserve the full output:

```bash
bash verify.sh 2>&1 | tee ~/tsoding-emacs30-verify.log
```

Do not disable package signature checking globally to work around archive issues.
