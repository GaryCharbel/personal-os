#!/usr/bin/env bash
# One-time setup: use the repository's versioned git hooks.
set -euo pipefail
cd "$(dirname "$0")/.."
git config core.hooksPath .githooks
chmod +x .githooks/* scripts/*.sh
echo "✔ Git hooks installed (.githooks). Pushes to main/develop are blocked; gates run before every push."
