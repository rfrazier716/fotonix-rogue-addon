#!/usr/bin/env bash
# Install/update FotonixRogue into a WoW Interface/AddOns folder.
# Finds candidate AddOns folders (Steam Proton prefixes, Lutris, Heroic,
# Bottles, plain installs), lets you pick one the first time, remembers it.
set -euo pipefail

ADDON="FotonixRogue"
SRC="$(cd "$(dirname "$0")" && pwd)/$ADDON"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/fotonix-rogue"
CONFIG="$CONFIG_DIR/addons-path"

find_candidates() {
    local roots=(
        "$HOME/.steam/steam/steamapps/compatdata"
        "$HOME/.local/share/Steam/steamapps/compatdata"
        "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/compatdata"
        "$HOME/Games"
        "$HOME/.local/share/lutris"
        "$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles"
        "$HOME"
    )
    for root in "${roots[@]}"; do
        [ -d "$root" ] || continue
        # Direct layout, plus one flavor folder in between (_classic_,
        # _classic_era_, _retail_, or a custom Forever folder name).
        find "$root" -maxdepth 8 -type d -path "*World of Warcraft*/Interface/AddOns" 2>/dev/null
        find "$root" -maxdepth 9 -type d -path "*World of Warcraft*/*/Interface/AddOns" 2>/dev/null
    done | sort -u
}

choose_path() {
    if [ -n "${ADDONS_PATH:-}" ]; then
        echo "$ADDONS_PATH"
        return
    fi
    if [ -f "$CONFIG" ]; then
        local saved
        saved="$(cat "$CONFIG")"
        if [ -d "$saved" ]; then
            echo "$saved"
            return
        fi
        echo "Saved AddOns path no longer exists: $saved" >&2
    fi

    mapfile -t candidates < <(find_candidates)
    if [ "${#candidates[@]}" -eq 0 ]; then
        echo "No WoW Interface/AddOns folder found automatically." >&2
        echo "Find it manually, then run:  ADDONS_PATH='/path/to/Interface/AddOns' ./install.sh" >&2
        echo "On Steam Deck it is usually under:" >&2
        echo "  ~/.steam/steam/steamapps/compatdata/<id>/pfx/drive_c/Program Files (x86)/World of Warcraft/" >&2
        exit 1
    elif [ "${#candidates[@]}" -eq 1 ]; then
        echo "${candidates[0]}"
    else
        echo "Found several AddOns folders:" >&2
        local i
        for i in "${!candidates[@]}"; do
            echo "  $((i + 1))) ${candidates[$i]}" >&2
        done
        read -rp "Pick one [1-${#candidates[@]}]: " pick
        if ! [[ "$pick" =~ ^[0-9]+$ ]] || [ "$pick" -lt 1 ] || [ "$pick" -gt "${#candidates[@]}" ]; then
            echo "Invalid pick: $pick" >&2
            exit 1
        fi
        echo "${candidates[$((pick - 1))]}"
    fi
}

DEST_PARENT="$(choose_path)"
mkdir -p "$CONFIG_DIR"
printf '%s\n' "$DEST_PARENT" > "$CONFIG"

DEST="$DEST_PARENT/$ADDON"
mkdir -p "$DEST"
cp "$SRC/$ADDON.toc" "$SRC/$ADDON.lua" "$DEST/"
echo "Installed $ADDON to: $DEST"

# FotonixGather: separate herbalism addon, same repo/installer.
# ADDONS="FotonixRogue" ./install.sh skips it.
if [ "${ADDONS:-both}" != "FotonixRogue" ]; then
    GATHER_SRC="$(cd "$(dirname "$0")" && pwd)/FotonixGather"
    GATHER_DEST="$DEST_PARENT/FotonixGather"
    mkdir -p "$GATHER_DEST"
    cp "$GATHER_SRC/FotonixGather.toc" "$GATHER_SRC/Logic.lua" \
        "$GATHER_SRC/FotonixGather.lua" "$GATHER_SRC/NOTICE.md" "$GATHER_DEST/"
    echo "Installed FotonixGather to: $GATHER_DEST"
    if [ ! -d "$DEST_PARENT/TrepDB" ]; then
        echo "NOTE: FotonixGather needs the TrepDB addon for spawn data."
        echo "Install it from https://www.curseforge.com/wow/addons/trepdb"
        echo "and enable it, or FotonixGather will show no pins."
    fi
fi

echo "Restart WoW or log out to character select, enable the addons in the AddOns list,"
echo "then in game run /fr test and /fg status. If one shows out of date, tick"
echo "'Load out of date AddOns' or copy the ## Interface: number from a working"
echo "addon's .toc into its .toc."
