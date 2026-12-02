<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/kingstack-banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo/kingstack-banner-light.svg">
    <img alt="Kingstack — One native binary. Seven coding agents." src="assets/logo/kingstack-banner-dark.svg" width="720">
  </picture>
</p>

# kingstack

Keep Claude Code, Codex, Cursor, Grok, Muse, OpenCode, and Antigravity on one set of rules, hooks, skills, and Headroom memory compression.

Latest public release: **v1.0.0**

## Install

### macOS & Linux (Homebrew)

```bash
brew tap hassanGH-GG/kingstack
brew install kingstack
$(brew --prefix kingstack)/libexec/kingstack-root/scripts/install.sh --upstreams-only
kingstack setup
```

### macOS & Linux (zero-auth bundle installer)

```bash
curl -fsSL https://raw.githubusercontent.com/hassanGH-GG/homebrew-kingstack/main/install.sh | bash
```

### Windows (PowerShell)

```powershell
irm https://raw.githubusercontent.com/hassanGH-GG/homebrew-kingstack/main/install.ps1 | iex
```

### Cloud sessions (Claude Code, Cursor, Codex)

Zero-auth containers can download `kingstack-bundle-v1.0.0.tar.gz` and the static Linux musl binary directly from [releases](https://github.com/hassanGH-GG/homebrew-kingstack/releases/tag/v1.0.0) using `cloud-session.sh`.

```bash
curl -fsSL https://raw.githubusercontent.com/hassanGH-GG/homebrew-kingstack/main/install.sh | bash -s -- --bundle --ref v1.0.0
```

## Check and link a native home

```bash
kingstack check --all --mode staged
kingstack setup --probe-auth
kingstack update --check
```
