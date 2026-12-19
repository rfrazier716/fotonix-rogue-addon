#!/usr/bin/env bash
# One-time Steam Deck setup: download the latest Fotonix Manager release
# from GitHub, install it to ~/.local/bin, and add a desktop entry so it
# shows up in Desktop Mode and can be added to Steam as a non-Steam game
# for Gaming Mode.
#
# Usage: FOTONIX_REPO=owner/repo ./bootstrap-deck.sh
set -euo pipefail

REPO="${FOTONIX_REPO:-rfrazier716/fotonix-rogue-addon}"
ASSET="fotonix-manager-linux-x86_64.tar.gz"
URL="https://github.com/$REPO/releases/latest/download/$ASSET"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading $URL"
curl -fL "$URL" -o "$TMP/$ASSET"
tar -xzf "$TMP/$ASSET" -C "$TMP"

mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" \
         "$HOME/.config/fotonix-manager"
install -m 0755 "$TMP/fotonix-manager" "$HOME/.local/bin/fotonix-manager"

# Desktop entry with this user's actual home path.
sed "s|/home/deck|$HOME|g" "$TMP/fotonix-manager.desktop" \
    > "$HOME/.local/share/applications/fotonix-manager.desktop"

printf 'repo = "%s"\n' "$REPO" > "$HOME/.config/fotonix-manager/config.toml"

echo "Installed. Launch 'Fotonix Manager' from Desktop Mode,"
echo "or in Steam: Games > Add a Non-Steam Game > Fotonix Manager,"
echo "and it will appear in your Gaming Mode library."
