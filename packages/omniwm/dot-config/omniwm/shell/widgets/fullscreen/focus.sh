#!/bin/sh
# Directional focus that leaves fullscreen first (Karabiner leader h/j/k/l,
# :omnifocus). Usage: focus.sh <left|right|up|down>
#
# A fullscreen window covers the rest of the workspace, so before moving focus
# turn fullscreen off for every window in the focused workspace and drop them
# back into their columns. toggle-fullscreen only acts on the focused window,
# so each other fullscreen window is focused in turn, toggled, and then focus
# returns to the starting window (toggled last) before the directional move.
ctl=/opt/homebrew/bin/omniwmctl
dir=$1

ws=$("$ctl" query workspaces --focused --fields id --format json 2>/dev/null |
	jq -r '.result.payload.workspaces[0].id // empty')
if [ -n "$ws" ]; then
	wins=$("$ctl" query windows --workspace "$ws" --fields id,is-focused,is-fullscreen,mode \
		--format json 2>/dev/null | jq -c '.result.payload.windows // [] | map(select(.mode == "tiling"))')
	focused=$(printf '%s' "$wins" | jq -r '.[] | select(.isFocused) | .id')
	others=$(printf '%s' "$wins" | jq -r '.[] | select(.isFullscreen and (.isFocused | not)) | .id')
	self=$(printf '%s' "$wins" | jq -r '.[] | select(.isFullscreen and .isFocused) | .id')

	for id in $others; do
		"$ctl" window focus "$id" >/dev/null 2>&1 &&
			"$ctl" command toggle-fullscreen >/dev/null 2>&1
	done
	[ -n "$others" ] && [ -n "$focused" ] && "$ctl" window focus "$focused" >/dev/null 2>&1
	[ -n "$self" ] && "$ctl" command toggle-fullscreen >/dev/null 2>&1
fi

"$ctl" command focus "$dir" >/dev/null 2>&1

# toggle-fullscreen emits no OmniWM event, and the focus move above emits none
# either at the edge of the workspace, so refresh the widget ourselves.
[ -n "$others$self" ] && exec "$(dirname "$0")/push.sh"
exit 0
