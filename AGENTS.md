# AGENTS.md

Personal dotfiles for Linux laptops + a Mac. "Eternally WIP, use at your own risk."

## Layout

Each tool/app lives in its own top-level directory ("module"). Everything at the repo root is tracked except submodule contents (see below).

Tracked top-level modules:

- `ai/` — opencode agents + config, aider, crush, hermes wrapper, and the skills (`skills/`)
- `alacritty/`, `helix/`, `kitty/`, `nvim/`, `emacs/` — editors/terminals
- `bash/`, `git/`, `tmux/`, `zellij/`, `ranger/`, `polybar/`, `waybar/`, `macchina/`, `neofetch/`, `wallpaper/`
- `wm/` — window managers: `awesome/`, `hyprland/`, `niri/`, `sway/`
- `linux/` — platform-specific: `flatpak/`, `fonts/`, `podman/`, `popos/`, `virtualbox/`
- `darwin/` — macOS: `Brewfile`, `defaults.sh`, `skhdrc`
- `nix/` — declarative package setup (flake), split into `modules/`
- `blocky/`, `ci-linting/`, `scripts/`, `templates/`, `nu/`

Root files: `Makefile`, `README.md`, `.gitmodules`, `.gitlab-ci.yml`, `.gitignore`.

## How modules are installed

- `make <module>` runs `./<module>/__module.sh` (targets: bash, emacs, git, helix, macchina, ranger, tmux, aider, alacritty, flatpak, wallpaper, nvim).
- `__module.sh` scripts are idempotent: they probe for the target file/dir/source line, log with `[module | HH:MM:SS]`, and only install when missing. Many symlink the whole module dir into `~/.config/<app>` (`ln -s`) rather than copying.
- `make sync` runs `git submodule update --init --recursive`. Modules whose configs are submodules (emacs, ranger, tmux) depend on it via `emacs: sync`, `ranger: sync`, `tmux: sync`.
- Some modules have `make` conveniences beyond install: `flatpak-update`, and `nix/` has its own `Makefile` (build/run/ci-run/upgrade via podman).
- The `all` target is `bash emacs git helix machina ranger tmux` (note: `machina` is a typo of the real `macchina` target).
- The `nu` target installs the nushell module (`./nu/__module.sh`), which symlinks `config.nu`/`env.nu` into `~/.config/nushell/`.
- `darwin/Brewfile.generated`, `bash/hidden.sh`, `kitty/themes`, `helix/runtime/`, `wm/niri/dms/profiles/` are gitignored local artifacts — don't rely on them.

## Git submodules

External configs/themes vendored as submodules (not vendored into this repo):

- `tmux/config/tpm`, `tmux/config/tmux` (catppuccin), `tmux/config/tmux-sensible`
- `ranger/colorschemes/dracula`
- `emacs/spacemacs`, `emacs/doomemacs`
- `linux/popos/themes/dracula-arturo`, `linux/popos/themes/Tela-icon-theme`

## CI (`.gitlab-ci.yml`)

Two jobs in the `test` stage:

1. `lint` — `shellcheck` on every `*.sh` (image `koalaman/shellcheck-alpine:stable`).
2. `test` — from `nix/`, `make ci-run` (image `quay.io/podman/stable`): builds the `nix/Dockerfile` image and runs `nix profile install . --impure` to prove the flake evaluates and installs.

## The Nix flake (`nix/flake.nix`)

Declarative package setup via `nix profile install` (single-user, no home-manager). Key structure:

- Overlays per system: `x86_64-linux`, `x86_64-darwin`, `aarch64-darwin` (work Mac).
- Linux overlays wrap GUI binaries with `nixGL` (alacritty, kitty, zed-editor, obsidian, niri) and alias `podman` as `docker`.
- Darwin overlays pin specific nixpkgs revisions for racket, solana-cli, bitwarden-cli, dotenvx; `noopOverlayARMDarwin` stubs packages that break the ARM Mac build (mangayomi, vlc, thc-hydra).
- `x86_64-darwin` is built from `pinnedDarwinX86Version` (`nixpkgs-26.05-darwin`) instead of the `nixpkgs` input: nixpkgs 26.11 dropped that platform and importing it throws. Bump that input only to a newer `*-darwin` branch.
- Cross-cutting overlays: `securePnpmShadow` (re-points CVE-flagged `pnpm_10_34_0` to the `pnpm_10` alias) and `ytDlpBun` (yt-dlp runs on bun).
- Package sets are composed from `modules/`: `apps.nix`, `langs.nix`, `essentials.nix`, `linux.nix`, `darwin.nix`, `work.nix`.
- `nix/Dockerfile` builds a throwaway image that installs the flake (`--impure`); `nix/config/` holds the nix.conf and nixpkgs config used both locally and in CI.

## AI config (`ai/`)

- `ai/opencode/` — opencode's own `opencode.jsonc`/`tui.jsonc` and the custom agents under `agent/`.
- `ai/skills/` — skills (practices, golang/typescript/vue-practices, code-organization, self-improving) installed by symlinking into `~/.agents/skills/` via `ai/skills/link.fish` (a fish script).
- `ai/aider/`, `ai/crush/`, `ai/hermes/` — other tool configs.

## Conventions

- Module scripts are bash with `#!/usr/bin/env bash`, use `realpath` + `BASH_SOURCE[0]` to locate themselves, and are idempotent with a `log()` helper.
- Git global config is applied via `git/gitconfig.sh`: `gitlab:`/`github:` SSH url `insteadOf` aliases, `master` default branch, `merge.ff false`, `pull.rebase true`, `core.excludesfile` = `git/git-excludesfile`, `meld` as merge tool, `nano` as editor.
- Secrets/local state live in gitignored files (e.g. `bash/hidden.sh`, generated Brewfile) — never commit them.
- Submodule-heavy modules need `make sync` before install.