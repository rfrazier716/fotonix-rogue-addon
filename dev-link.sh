#!/usr/bin/env bash
# Dev loop: symlink the repo's addon folder straight into the Proton
# prefix, so editing the Lua in the repo is instantly live in game.
# Then the test loop is just: edit -> /reload in game -> /fr test.
# (New files or .toc changes still need a full game restart; WoW only
# scans the AddOns folder at startup.)
set -euo pipefail

ADDON="FotonixRogue"
SRC="$(cd "$(dirname "$0")" && pwd)/$ADDON"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/fotonix-rogue/addons-path"

if [ -n "${ADDONS_PATH:-}" ]; then
    DEST_PARENT="$ADDONS_PATH"
elif [ -f "$CONFIG" ]; then
    DEST_PARENT="$(cat "$CONFIG")"
else
    echo "No saved AddOns path. Run ./install.sh once first," >&2
    echo "or: ADDONS_PATH='/path/to/Interface/AddOns' ./dev-link.sh" >&2
    exit 1
fi

DEST="$DEST_PARENT/$ADDON"
if [ -e "$DEST" ] && [ ! -L "$DEST" ]; then
    echo "Replacing installed copy at $DEST with a symlink to $SRC"
    rm -rf "$DEST"
fi
ln -sfn "$SRC" "$DEST"
echo "Linked: $DEST -> $SRC"
echo "Edit the Lua, then /reload in game. Unlink with: rm '$DEST' && ./install.sh"
