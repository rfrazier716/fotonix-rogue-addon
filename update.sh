#!/usr/bin/env bash
# Pull the latest FotonixRogue (if this is a git clone) and reinstall it.
set -euo pipefail
cd "$(dirname "$0")"
if [ -d .git ]; then
    git pull --ff-only || echo "git pull failed; installing the local copy as-is."
fi
./install.sh
