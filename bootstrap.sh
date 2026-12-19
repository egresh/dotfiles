#!/bin/sh
# Install the Brewfile, link every package, then do what stow can't: mise tools, fish plugins,
# generated completions, tmux plugins, a first tinty theme.
# Safe to re-run; re-run after upgrading sesh/tinty/omniwmctl to refresh completions.
set -eu
cd "$(dirname "$0")"

command -v brew >/dev/null 2>&1 || { echo "Homebrew not found: install it first (https://brew.sh)" >&2; exit 1; }
brew bundle install --no-upgrade

# stow would create ~/.ssh world-readable
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
for dir in packages/*/; do stow "$(basename "$dir")"; done

# Karabiner and sketchybar watch their own directory for changes, so stow's per-file links won't do:
# each gets one symlink to the whole directory.
for dir in dirlinks/*/; do
  name=$(basename "$dir")
  link=${XDG_CONFIG_HOME:-$HOME/.config}/$name
  [ ! -e "$link" ] || [ -L "$link" ] || { echo "$link exists and isn't a symlink: move it aside first" >&2; exit 1; }
  ln -sfn "$PWD/dirlinks/$name" "$link"
done

# Claude Code refuses hooks reached through stow's per-file links, so the mod gets a directory link too
mkdir -p "$HOME/.claude/mods"
ln -sfn "$PWD/mods/reprint" "$HOME/.claude/mods/reprint"

# sketchybarrc needs the SbarLua module, and its compiled helpers are gitignored
if [ ! -d "$HOME/.local/share/sketchybar_lua" ]; then
  sbarlua=$(mktemp -d)
  git clone -q https://github.com/FelixKratz/SbarLua.git "$sbarlua"
  (cd "$sbarlua" && make install)
  rm -rf "$sbarlua"
fi
make -C dirlinks/sketchybar/helpers
brew services start sketchybar

# Tinycast's palette hotkey (⇧⌥⌘Esc): what the Karabiner right control/shift tap rules send
defaults write com.tinycast.app hotkey.togglePalette -string '{"combo":{"_0":{"carbonModifiers":2816,"carbonKeyCode":53}}}'

# Hammerspoon only reads ~/.hammerspoon unless told otherwise
defaults write org.hammerspoon.Hammerspoon MJConfigFile -string '~/.config/hammerspoon/init.lua'

# launchd jobs (Homebrew autoupdate) and Dock-launched apps never read config.fish;
# local.env.xdg gives them XDG_CONFIG_HOME at every login, so load it now too
launchctl print "gui/$(id -u)/local.env.xdg" >/dev/null 2>&1 ||
  launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.env.xdg.plist"

# OmniShell widgets fed by watchers (fullscreen marker, layout mode); stow linked their LaunchAgents,
# launchd still has to load them
for plist in packages/omniwm/Library/LaunchAgents/local.omnishell.*.plist; do
  agent=$(basename "$plist" .plist)
  launchctl print "gui/$(id -u)/$agent" >/dev/null 2>&1 ||
    launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/$agent.plist"
done

# psql won't create the directory its HISTFILE points into
mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/psql"

# Runtimes first: the tinty step below needs ruby. graphify can't be in the Brewfile because uv comes from mise.
mise install
mise exec -- uv tool install graphifyy

# fisher bootstraps itself, then installs everything listed in fish_plugins
fish -c 'type -q fisher; or curl -sL https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source; fisher update'

# These tools don't ship fish completions (mise and workmux do, via Homebrew), so generate them.
comp=${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions
mkdir -p "$comp"
gen() {
  name=$1; shift
  if command -v "$name" >/dev/null 2>&1 && "$@" >"$comp/$name.fish.tmp"; then
    mv "$comp/$name.fish.tmp" "$comp/$name.fish"
  else
    rm -f "$comp/$name.fish.tmp"; echo "skipped $name completions (not installed or generation failed)"
  fi
}
gen sesh sesh completion fish
gen tinty tinty generate-completion fish
gen omniwmctl omniwmctl completion fish

# TPM can't install itself; once cloned it installs the plugins tmux.conf lists
tpm=${XDG_CONFIG_HOME:-$HOME/.config}/tmux/plugins/tpm
[ -d "$tpm" ] || git clone -q https://github.com/tmux-plugins/tpm "$tpm"
"$tpm/bin/install_plugins"

# tinty starts with no schemes or theme; apply via fish so its wrapper runs apply-extras
tinty sync
tinty current >/dev/null 2>&1 ||
  fish -c "tinty apply $(tinty config | sed -n 's/^default-scheme = "\(.*\)"/\1/p')"
