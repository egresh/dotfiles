#!/bin/sh
# Run after ./bootstrap.sh on a new machine: did Homebrew, mise, fish, tmux and tinty end up fully set up?
# (test.sh is hermetic; this checks the real HOME, including what bootstrap fetched.)
cd "$(dirname "$0")" || exit 1
rc=0
bad() { echo "FAIL $*"; rc=1; }

brew bundle check --no-upgrade >/dev/null 2>&1 || bad "Brewfile is not fully installed"

[ -z "$(mise ls --missing 2>/dev/null)" ] || bad "mise tools are missing"
mise exec -- uv tool list 2>/dev/null | grep -q '^graphifyy ' || bad "graphify is not installed"

fish -c 'functions -q fisher' || bad "fisher is not installed"

for p in $(grep -v '^#' packages/fish/dot-config/fish/fish_plugins); do
  fish -c 'contains -- $argv[1] $_fisher_plugins' "$p" || bad "plugin not installed: $p"
done

# A real completion file in one of fish's completion dirs (config dir or Homebrew's vendor dir).
# Not `complete -C`: that is never empty (file names, man-page-generated completions).
for t in sesh tinty omniwmctl workmux mise; do
  command -v "$t" >/dev/null 2>&1 || { echo "skip $t (not installed)"; continue; }
  fish -c 'for d in $fish_complete_path
             string match -q "*generated_completions" $d; and continue
             test -s $d/$argv[1].fish; and exit 0
           end; exit 1' "$t" || bad "no fish completion file for $t"
done

[ -x "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/plugins/tpm/tpm" ] || bad "TPM is not installed"

tinty current >/dev/null 2>&1 || bad "no tinty theme applied"
[ -e "${XDG_CONFIG_HOME:-$HOME/.config}/kitty/current-theme.conf" ] || bad "kitty has no current theme"
for dir in dirlinks/*/; do
  name=$(basename "$dir")
  [ -L "${XDG_CONFIG_HOME:-$HOME/.config}/$name" ] || bad "$name config is not a directory symlink"
done
[ -L "$HOME/.claude/settings.json" ] || bad "Claude settings.json is not a symlink (Claude Code or a plugin replaced it?)"
[ -f "$HOME/.claude/themes/tinty.json" ] || bad "Claude has no tinty theme (run tinty apply)"
claude plugin list 2>/dev/null | grep -A3 'reprint@inline' | grep -q '✔ loaded' || bad "reprint mod did not load"
[ -f "$HOME/.local/share/sketchybar_lua/sketchybar.so" ] || bad "SbarLua is not installed"
for helper in event_providers/cpu_load/bin/cpu_load event_providers/network_load/bin/network_load menus/bin/menus; do
  [ -x "dirlinks/sketchybar/helpers/$helper" ] || bad "sketchybar helper is not built: $helper"
done

# one-shot agent: it exits after setting the variable, so check the result, not the job.
# Read the GUI domain directly: `launchctl getenv` asks the caller's session, which is
# empty when verify.sh runs outside the Aqua session (ssh, Claude Code's shell).
launchctl print "gui/$(id -u)" 2>/dev/null | grep -qF "XDG_CONFIG_HOME => $HOME/.config" ||
  bad "XDG_CONFIG_HOME is not set for launchd (LaunchAgent local.env.xdg)"

for plist in packages/omniwm/Library/LaunchAgents/local.omnishell.*.plist; do
  agent=$(basename "$plist" .plist)
  launchctl print "gui/$(id -u)/$agent" 2>/dev/null | grep -q 'state = running' ||
    bad "OmniShell watcher (LaunchAgent $agent) is not running"
done

# packages/zsh/dot-zshenv puts GNU tools first for zsh (and so for Claude Code's Bash tool).
for t in sed find date grep; do
  zsh -c "$t --version" 2>/dev/null | grep -q GNU || bad "$t is not GNU in zsh"
done

[ $rc -eq 0 ] && echo ok
exit $rc
