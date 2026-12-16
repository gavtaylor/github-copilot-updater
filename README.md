# github-copilot-updater

A small standalone script that checks for and installs the latest
[GitHub Copilot desktop app](https://github.com/github/app) release on Linux.

## Why this exists

GitHub/Microsoft do not currently ship an auto-update mechanism for the Linux
build of the Copilot app (rpm or deb). This script fills that gap: it checks
the latest GitHub release, compares it to what's installed, and installs the
update if one is available.

## Requirements

- `curl`
- One of:
  - `dnf` or `yum` + `rpm` (Fedora, RHEL, openSUSE, etc.)
  - `apt-get` + `dpkg` (Debian, Ubuntu, etc.)
- `jq` (optional, recommended, the script falls back to `grep`/`cut` if not installed)
- `sudo` access to install packages

## Installation

Clone this repo, or download the script directly:

```bash
curl -fsSL https://raw.githubusercontent.com/gavtaylor/github-copilot-updater/main/update-copilot.sh -o ~/.local/bin/update-copilot
chmod +x ~/.local/bin/update-copilot
```

Make sure `~/.local/bin` is on your `PATH`. Then run it whenever you want to check for updates:

```bash
update-copilot
```

### Using it as a shell function instead

If you'd rather source it as a bash function (e.g. from your `.bashrc` or a
`bashrc.d/` snippet), download the script somewhere permanent and source it:

```bash
curl -fsSL https://raw.githubusercontent.com/gavtaylor/github-copilot-updater/main/update-copilot.sh -o ~/.bashrc.d/update-copilot.sh
```

```bash
# in .bashrc
for f in ~/.bashrc.d/*.sh; do source "$f"; done
```

The script detects whether it's being run directly or sourced, and only
auto-executes when run directly, so sourcing it just makes the
`update-copilot` function available in your shell without running it.

### Integrate with DNF5

The DNF5 Actions plugin maintains a local repository, allowing Copilot updates
to appear in DNF's normal transaction. From a trusted local clone, install:

```bash
sudo dnf install libdnf5-plugin-actions createrepo_c jq curl
sudo install -d -m 755 /usr/local/libexec/github-copilot-updater
sudo install -m 755 dnf/refresh-repository.sh /usr/local/libexec/github-copilot-updater/refresh-repository
sudo install -m 755 dnf/cleanup-repository.sh /usr/local/libexec/github-copilot-updater/cleanup-repository
sudo install -d -m 755 /etc/dnf/libdnf5-plugins/actions.d
sudo install -m 644 dnf/copilot-updater.actions /etc/dnf/libdnf5-plugins/actions.d/copilot-updater.actions
sudo install -m 644 dnf/github-copilot.repo /etc/yum.repos.d/github-copilot.repo
```

Before DNF resolves a transaction, the hook compares the installed RPM version
with the latest GitHub release. When a newer version is available, it downloads
the RPM and generates repository metadata. This download happens **before**
DNF asks for confirmation; the RPM is reused on subsequent checks. If Copilot
isn't installed, the hook does not install it. The hook runs only when DNF is
run as root; unprivileged queries use the last prepared repository. Cache-only
operations do not contact GitHub.

The upstream RPM is unsigned, so package signature verification is disabled
**only for this local repository**. The release API and RPM download require
HTTPS, including redirects. The download is checked against the SHA-256 digest
published by GitHub's release API; this is not a publisher signature. Keep the
scripts, repository configuration and repository directory root-owned, and
update them only from a trusted checkout.

Failed refreshes are reported without blocking unrelated DNF operations; the
previous repository remains available. After a successful Copilot installation
or upgrade, the post-transaction hook removes old repository snapshots if the
current repository version matches the installed RPM. It retains the current
repository and preserves snapshots on failed transactions. To disable the
integration, remove both the `.actions` file and the
`github-copilot.repo` file. The manual script remains available separately.

## What it does

1. Reads the currently installed version (`rpm -q` or `dpkg-query`).
2. Fetches the latest release tag from the GitHub API.
3. If already up to date, exits with no changes.
4. If an update is available, prompts for `sudo` up front (before the ~300-400MB
   download, not after), downloads the correct package for your package
   manager, and installs it.
5. Verifies the installed version actually matches the expected version after
   install, this catches package managers reporting a false "success" on a
   no-op transaction.
6. Warns (without blocking) if the GitHub Copilot process is still running,
   since closing the window only minimises it to the tray on most desktop
   environments. It needs to be fully quit and relaunched to pick up the new
   version.

## Known limitations

- **Manual script: no checksum/signature verification.** The standalone script
  downloads over HTTPS but does not check the digest published by GitHub's
  release API. The upstream RPM and DEB assets are unsigned.
- Only supports `x64` builds. Open an issue/PR if you need `arm64` support.

## Contributing

This is intentionally kept small and dependency-light. PRs welcome for genuine
bug fixes or missing distro support, please avoid scope creep into a general
Copilot CLI/config manager, that's a different project.

## License

MIT, see [LICENSE](LICENSE).
