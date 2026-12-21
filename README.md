<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/kingstack-banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo/kingstack-banner-light.svg">
    <img alt="Kingstack — One native binary. Seven coding agents." src="assets/logo/kingstack-banner-dark.svg" width="720">
  </picture>
</p>

# kingstack

Keep Claude Code, Codex, Cursor, Grok, Muse, OpenCode, and Antigravity on one set of rules, hooks, skills, and Headroom memory compression.

Latest public release: **v1.5.1**

## Install

### macOS (Homebrew)

```bash
brew tap hassanGH-GG/kingstack
brew install kingstack
$(brew --prefix kingstack)/libexec/kingstack-root/scripts/install.sh --upstreams-only
kingstack setup
```

### macOS (zero-auth bundle installer)

```bash
curl -fsSL https://raw.githubusercontent.com/hassanGH-GG/homebrew-kingstack/main/install.sh | bash
```

### Windows (PowerShell)

```powershell
irm https://raw.githubusercontent.com/hassanGH-GG/homebrew-kingstack/main/install.ps1 | iex
```

## Check and link a native home

```bash
kingstack check --all --mode staged
kingstack setup --probe-auth
kingstack update --check
```
