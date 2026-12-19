# dots

One stow package per tool under `packages/`, each mirroring its path under `~`.

    stow fish        # link a package (run from the repo root; .stowrc sets dir, target, --no-folding, --dotfiles)
    stow -D fish     # unlink

`--no-folding` keeps directories real, so files a tool writes next to your config
(fisher plugins, generated completions) stay out of the repo.

## launchd environment

Anything launchd starts (LaunchAgents such as the Homebrew autoupdate job, and apps
opened from the Dock, Spotlight or `open`) gets a minimal environment and never reads
`config.fish`, so the variables set there don't reach it.

`packages/launchd/Library/LaunchAgents/local.env.xdg.plist` closes that gap for
`XDG_CONFIG_HOME`. At each login it runs `launchctl setenv XDG_CONFIG_HOME ~/.config`
and exits, and every process launchd starts after that inherits the variable. The main
reason is Homebrew: with the variable unset, brew looks for `~/.homebrew/trust.json`
instead of `~/.config/homebrew/trust.json`, so the nightly autoupdate skips every
trusted third-party tap (and the setup would need a `~/.homebrew` directory).

    launchctl bootstrap gui/(id -u) ~/Library/LaunchAgents/local.env.xdg.plist   # load now (bootstrap.sh does this)
    launchctl print gui/(id -u) | grep XDG_CONFIG_HOME                           # check it

It only affects processes started afterwards: restart an app that was already running
to give it the variable.

## Tests

    ./test.sh        # stows every package into a temp HOME and checks the links

Package-specific checks live in `tests/<pkg>.sh` (run if present, given the temp HOME as `$1`).
