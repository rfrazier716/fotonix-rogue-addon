#!/usr/bin/env bash
# Pull the latest FotonixRogue (if this is a git clone) and reinstall it.
# BRANCH=<name> checks out that branch first, e.g. to test a PR branch:
#   BRANCH=my-pr-branch ./update.sh
#   BRANCH=main ./update.sh        # back to main
set -euo pipefail
cd "$(dirname "$0")"
if [ -d .git ]; then
    if [ -n "${BRANCH:-}" ]; then
        git fetch origin "$BRANCH" || true
        git checkout "$BRANCH"
    fi
    git pull --ff-only || echo "git pull failed; installing the local copy as-is."
    echo "Branch: $(git rev-parse --abbrev-ref HEAD)"
fi
./install.sh
