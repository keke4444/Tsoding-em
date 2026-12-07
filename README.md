# dotfiles #

Just config files for some programs that I actively use.

# Requirements #

* Emacs 24.5+
* rxvt-unicode v9.19+
* zsh 5.0.2+ (with oh-my-zsh)
* tmux 1.8+
* Git
* Any Linux distribution or Windows 7+
* Internet connection

# Deployment #

For Linux, clone the repo somewhere and run `deploy.sh`. For Windows 7+,
clone the repo somewhere and run `deploy.ps1` as Administrator.

---

# Later updated:

## Kali Linux: GNU Emacs 30.2 (GTK) + Tsoding Emacs Configuration

This section documents a working deployment on Kali Linux using the repository's original Emacs configuration. The original README sections above are retained unchanged.

### Tested environment

- OS: Kali GNU/Linux Rolling (reported system version: 2025.1)
- Architecture: amd64
- GNU Emacs: 30.2, package version `1:30.2+1-11`
- GUI build: `emacs-gtk` (GTK graphical build)
- APT mirror: Tsinghua University Kali mirror
- Configuration source: this dotfiles repository
- Network access: required for package archives and package installation

> Use the distribution package `emacs-gtk` rather than compiling an older Emacs release. On the tested Kali rolling repository, APT provided Emacs 30.2 directly.

### 1. Update package indexes and install the graphical Emacs build

The following commands update package indexes only; they do not perform a full system upgrade.

```bash
sudo apt update

sudo apt install -y \
  emacs-gtk \
  git \
  curl \
  ca-certificates \
  astyle
```

Check the installed package and executable:

```bash
apt-cache policy emacs-gtk
emacs --version
command -v emacs
```

The tested package version was:

```text
emacs-gtk: 1:30.2+1-11
GNU Emacs 30.2
```

On this Kali system, the GTK build was available as `/usr/bin/emacs`. Do not assume that a package named `emacs` must be installed separately; verify the installed executable and version.

### 2. Clone the dotfiles repository

Keep the repository in a stable directory. For example:

```bash
mkdir -p ~/src
cd ~/src
git clone https://github.com/keke4444/Tsoding-em.git tsoding-dotfiles
cd ~/src/tsoding-dotfiles
```

If the repository has already been cloned, reuse the existing working tree. Do not run `git pull` blindly if you have local modifications.

### 3. Back up existing Emacs files

The deployment links the repository's Emacs configuration into the home directory. Back up existing files and directories first.

```bash
backup="$HOME/tsoding-emacs-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"

for item in .emacs .emacs.custom.el .emacs.local .emacs.rc .emacs.snippets; do
  if [ -e "$HOME/$item" ] || [ -L "$HOME/$item" ]; then
    cp -a "$HOME/$item" "$backup/"
  fi
done

printf 'Backup directory: %s\n' "$backup"
```

Keep the printed backup path. The deployment script may stop if a destination already exists and is not a symlink; inspect and resolve such conflicts manually instead of deleting user data.

### 4. Deploy the original Emacs configuration

The repository contains a root `MANIFEST` that lists the Emacs configuration files. Run the repository deployment script as the normal user, not with `sudo`:

```bash
cd ~/src/tsoding-dotfiles
chmod +x deploy.sh
./deploy.sh MANIFEST
```

The Emacs entries in `MANIFEST` include:

- `.emacs`
- `.emacs.rc`
- `.emacs.snippets`
- `.emacs.local`
- `.emacs.custom.el`

The deployment script creates symlinks into the home directory. It is not necessary to run the whole Linux manifest just to deploy Emacs; `MANIFEST.linux` contains additional desktop, terminal, and other application configuration.

### 5. Configure the MELPA mirror

The original configuration declares MELPA in `.emacs.rc/rc.el`. On the tested network, the direct MELPA endpoint was unreliable, while the Tsinghua mirror loaded the package index successfully.

In `~/.emacs.rc/rc.el`, change the MELPA archive entry to:

```elisp
(add-to-list 'package-archives
             '("melpa" . "https://mirrors.tuna.tsinghua.edu.cn/elpa/melpa/") t)
```

Comment out or replace the original direct entry:

```elisp
;; (add-to-list 'package-archives
;;              '("melpa" . "https://melpa.org/packages/") t)
```

Keep GNU ELPA enabled. The mirror change applies to MELPA; it does not replace GNU ELPA or the NonGNU archive.

### 6. Initialize package archives and verify package signing

The configuration uses GNU ELPA and MELPA. Package signature checking should remain enabled; do not work around archive errors by globally disabling package signature verification.

The GNU ELPA keyring update package was used during setup. If Emacs reports a missing or outdated GNU ELPA signing key, start a clean batch session and update the keyring:

```bash
emacs --batch --eval '
(progn
  (require '''package)
  (setq package-check-signature t)
  (package-initialize)
  (package-refresh-contents)
  (package-install '''gnu-elpa-keyring-update))'
```

Then refresh the GNU ELPA archive and the configured MELPA mirror:

```bash
emacs --batch --eval '
(progn
  (require '''package)
  (setq package-check-signature t)
  (package-initialize)
  (package-refresh-contents)
  (princ "Package archive refresh completed.\n"))'
```

A manual GPG verification of the downloaded GNU ELPA `archive-contents` and its detached signature succeeded during this deployment. GPG displayed the expected signing key and reported a good signature, while also warning that the key was not locally trusted. A good cryptographic signature confirms the file matches that key; the local trust warning is a separate Web-of-Trust status and should not be misreported as a failed signature.

### 7. Install the packages required by the configuration

The repository's Emacs configuration uses `rc/require` declarations to install missing packages when Emacs initializes. Start Emacs with the deployed configuration and allow the package installation process to finish. Keep the network connection available during the first launch.

For a batch initialization test, use:

```bash
emacs --batch --debug-init
```

If the process exits because of an initialization error, capture the output before changing configuration:

```bash
emacs --batch --debug-init 2>&1 | tee ~/tsoding-emacs-debug.log
```

The first successful deployment attempt encountered an incomplete generated bootstrap file (`End of file during parsing`). The bootstrap script was corrected and the package installation was rerun. Do not assume that an interrupted bootstrap has completed successfully.

### 8. Verify the installed Emacs version and initialization

Check the executable:

```bash
emacs --version
```

Check the configuration in batch mode:

```bash
emacs --batch --debug-init
```

A successful initialization test should return exit code `0`. The final successful test in this deployment printed:

```text
TSODING_INIT_OK: full init loaded
```

This confirms that the full Emacs initialization completed in batch mode. It does not by itself test every interactive command or GUI feature.

### 9. Launch the graphical Emacs

Launch the GTK graphical application from the desktop application menu, or run:

```bash
emacs
```

If you have multiple Emacs installations, check which executable is being launched:

```bash
command -v emacs
emacs --version
```

### 10. Troubleshooting notes from the deployment

#### APT reports that `emacs-gtk` is unavailable

Do not guess the package version or add an unrelated Debian repository. Refresh the Kali package index and inspect the candidate:

```bash
sudo apt update
apt-cache policy emacs-gtk
apt-cache search '^emacs-gtk$'
```

On the tested Kali rolling mirror, `emacs-gtk` was available as `1:30.2+1-11`.

#### A shell script exits with code 141

Exit code 141 commonly indicates that a process in a pipeline received SIGPIPE. Avoid piping commands such as `apt-cache` into a consumer that exits early when the script uses `set -o pipefail`. Capture the complete command output first, then filter it separately.

#### MELPA download times out

A curl transfer may time out even if a wrapper prints an HTTP status line. Treat a timeout as an incomplete download, not a successful archive refresh. Use the configured mirror and rerun the package refresh; verify that Emacs itself prints `Package refresh done`.

#### `End of file during parsing` in a bootstrap file

This indicates that Emacs reached the end of the Lisp file while it was still expecting more syntax. Inspect the exact file named in the error, regenerate or correct the incomplete bootstrap file, and rerun the batch installation. Do not edit the original Tsoding configuration merely to hide a broken generated helper.

#### Packages unavailable

The final package installation report was:

| Result | Count |
|---|---:|
| Newly installed | 45 |
| Already installed | 6 |
| Failed | 3 |

The three packages that could not be installed from the configured archives were:

- `love-minor-mode`
- `helm-git-grep`
- `helm-cmd-t`

Emacs initialization nevertheless completed successfully with exit code `0`. These three unavailable packages should be treated as known limitations of this tested deployment, not as successfully installed packages. Features that depend on them may be unavailable.

### Deployment result

The tested Kali setup reached the following state:

- GNU Emacs 30.2 GTK graphical build installed.
- Original Tsoding Emacs configuration deployed.
- MELPA configured to use the Tsinghua mirror.
- GNU ELPA signing key imported and signature verification checked.
- 45 packages newly installed and 6 already present.
- 3 unavailable packages documented above.
- Full batch initialization completed with exit code `0`.
- Graphical Emacs launched successfully.

This is a record of the tested Kali deployment, not a guarantee that every package archive or third-party package will remain available indefinitely.
