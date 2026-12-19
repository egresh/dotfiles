# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

macOS dotfiles managed with GNU Stow. See `README.md` for the short version.

## Git

Any changes should be checked out into a new git worktree. Workmux is used to manage worktrees.

## Layout

- **`packages/<tool>/`** — one stow package per tool, each mirroring its path under `~`. `.stowrc` (repo root) sets `--dir=packages --target=$HOME --no-folding --dotfiles`, so run `stow <pkg>` / `stow -D <pkg>` from the repo root. `--dotfiles` means `dot-config/` → `~/.config/`, `dot-claude/` → `~/.claude/`, etc. `--no-folding` keeps directories real, so tool-generated files stay out of the repo.
- **`dirlinks/`** — karabiner and sketchybar. These watch their own directory, so instead of stow, `bootstrap.sh` makes one symlink per directory at `~/.config/<name>`.
- **`mods/reprint/`** — a Claude Code mod (TypeScript hooks). Linked as a whole directory to `~/.claude/mods/reprint` by `bootstrap.sh` (Claude Code rejects hooks reached via per-file symlinks); loaded via `CLAUDE_CODE_PLUGIN_DIRS` in `packages/claude/dot-claude/settings.json`. Don't stow it.
- **`Brewfile`** — everything installed via Homebrew.

## Scripts

- **`./bootstrap.sh`** — new-machine setup, safe to re-run: `brew bundle`, stows every package, makes the dirlinks and mod link, installs SbarLua and builds the sketchybar helpers, sets `defaults` (Hammerspoon config path, Tinycast hotkey), `mise install`, fisher plugins, generated fish completions (sesh, tinty, omniwmctl), TPM plugins, and a first tinty theme.
- **`./test.sh`** — hermetic: stows every package into a temp HOME and checks every file is a correct symlink, nothing is broken, and no tracked file is gitignored. Then runs `tests/<pkg>.sh $sandbox_home` if it exists (currently `fish`, `nvim-refs`, `tinted-theming`). Run this after adding/moving files in a package.
- **`./verify.sh`** — checks the *real* HOME after bootstrap (Brewfile, mise, fisher plugins, completions, TPM, tinty theme, dirlinks, Claude settings symlink, reprint mod, sketchybar helpers).

When adding a package, add any non-stow setup step to `bootstrap.sh` and a matching check to `verify.sh`. Tool-generated or machine-local files belong in `.gitignore`, not the repo.

## Theming (tinty)

`packages/tinted-theming/` configures tinty (base16/base24). The fish `tinty` wrapper (`functions/tinty.fish`) runs `hooks/apply-extras.rb` after `apply`/`cycle`, which propagates the scheme to things tinty can't theme natively: sketchybar (`tinty_palette.lua`), OmniWM `settings.luau` (rewrites colours in place), nushell, workmux, and Claude Code (`~/.claude/themes/tinty.json`, `~/.claude/statusline-colors.env`). It must write *through* stowed symlinks, not replace them (covered by `tests/tinted-theming.sh`).

## Claude Code (`packages/claude`)

Links `CLAUDE.md`, `settings.json`, `statusline-command.sh` and `agents/` into `~/.claude`, which stays a real directory. Claude Code writes `settings.json` through the symlink, so `/model`, `/config` and plugin installs show up as repo diffs — commit what's worth keeping. Machine-specific env vars go in the untracked fish `conf.d/local.fish`. Details in `claude_readme.txt`.

## Neovim

Only the LazyVim config is tracked: `packages/lazyvim/dot-config/lazyvim/` (plugins in `lua/plugins/`). Launchers in `packages/bin/bin/` set `NVIM_APPNAME`:

| Command | `NVIM_APPNAME` |
|---------|----------------|
| `sl` | `lazyvim` (tracked config) |
| `evim` | `lazyvim` — fzf picker over the config's Lua files |
| `sc` | `lazyvim_clean` |
| `st` | `lazyvim_test` |
| `sk` | `kickstart.nvim` |

`bin/nvim-refs` (tmux + fzf) opens `path:line` refs from a pane (e.g. Claude's output) in that worktree's nvim; its socket naming must match `lua/config/autocmds.lua`.

## Key configs by tool

- **Fish** (primary shell): `packages/fish/dot-config/fish/config.fish` — mise, zoxide, starship, fzf, carapace. Plugins via fisher (`fish_plugins`); `fish_variables`, `conf.d/` and generated completions are gitignored.
- **Nushell**: `packages/nushell/`.
- **OmniWM** (tiling WM): `packages/omniwm/dot-config/omniwm/settings.luau` (0.9+; a Luau table literal — OmniWM converted the old `settings.toml`, which it no longer reads) — also edited by the OmniWM GUI, by tinty's hook and by sketchybar's `bar.lua` (built-in display's `outerGapTop`), so expect diffs. OmniWM writes through the stow symlink and live-reloads external edits. Driven via `omniwmctl`; Karabiner leader keys call it (`:omni` template).
- **OmniShell** (OmniWM's Luau bar): `packages/omniwm/dot-config/omniwm/shell/` — `shell.luau` (bar `height` sizes every icon via `lib/look.luau`), `lib/` overrides of the bundled skin, and widgets fed by `push.sh` scripts because OmniShell gives bar widgets no such data: `widgets/fullscreen/` (`local.omnishell.fullscreen` LaunchAgent, Karabiner leader-f, and `focus.sh` behind leader h/j/k/l, which un-fullscreens the workspace before moving focus) and `widgets/layout/` (niri/dwindle, `local.omnishell.layout`); bootstrap/verify handle every `local.omnishell.*` agent. The bar sits below the menu bar with `reserveLayoutSpace = false`, so `gaps.outer.top` in `settings.luau` (and the built-in display's `outerGapTop` override) must clear the bar's bottom edge by hand: 28 − `yOffset` + `height` + 6 (now 62; the 6 leaves room for OmniWM's 2.5pt focus border, which is drawn outside the window). dwindle windows sit at exactly that gap; niri adds its 16pt window gap on top. OmniWM manages `shell/default/`, `omniwm.d.luau` and `.luaurc`, and the tinty hook generates `themes/tinty.luau` (themes must be Luau since 0.9): none are tracked. OmniWM may also write `shell.luau` from its GUI, so expect diffs.
- **Sketchybar**: `dirlinks/sketchybar/` — Lua (SbarLua); WM backend in `wm/omniwm/`; C helpers built via `helpers/makefile` (binaries gitignored).
- **Karabiner**: `dirlinks/karabiner/karabiner.edn` (Goku) generates `karabiner.json`.
- **Terminals**: `packages/kitty/`, `packages/wezterm/`.
- **tmux**: `packages/tmux/dot-config/tmux/tmux.conf` — TPM plugins; sessions via `sesh`, worktrees via `workmux`.
- **Hammerspoon**: `packages/hammerspoon/dot-config/hammerspoon/` (bootstrap points Hammerspoon at it). Modules are globals so Karabiner can call them via `hs -c`. `jumplist.lua` is a Vim-style focus jump list (space+w back, space+e forward, space+a picker) over OmniWM windows, Zen tabs and tmux panes (tmux.conf hooks call `jumplist.poke()`); Zen tabs come from `bin/zen-tabs` (session-store reader) and the Accessibility tree. `lens.lua` watches Bazecor's backups and runs `~/dev/lens/refresh.sh` (a clone of gaberger/lens, not tracked here) after each keymap save.
- **Git / SSH**: `packages/git/`, `packages/ssh/` — commit signing and GitHub keys via 1Password SSH agent.
- **Runtimes**: `packages/mise/`.
- **launchd environment**: `packages/launchd/Library/LaunchAgents/local.env.xdg.plist` runs `launchctl setenv XDG_CONFIG_HOME ~/.config` at login, because launchd jobs and Dock/Spotlight apps never read `config.fish`. Without it the Homebrew autoupdate job reads `~/.homebrew/trust.json` and skips trusted third-party taps. Bootstrap loads it; verify reads it from `launchctl print gui/<uid>` (`launchctl getenv` only sees the caller's session, which is empty outside the GUI session).
- Others: `inputrc`, `pry`, `psql`, `ripgrep`, `sqlite3`, `starship`.
