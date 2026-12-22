#!/usr/bin/env bash
# Runs CI's quality gates locally. Usage: scripts/check.sh [--fast]
#   --fast  skips regenerating code (used by the pre-push hook; CI still
#           checks generated code on every PR)
# Differences from CI: the secret scan runs only if `gitleaks` is installed,
# tests run on this machine's OS only, and no release build is made (use
# `flutter build <platform> --release` for that).
set -euo pipefail
cd "$(dirname "$0")/.."

# Use the Flutter version CI pins. Order: $FLUTTER_BIN, then a matching SDK in
# a sdks folder (e.g. C:/flutter-sdks/3.50.2/flutter or ~/flutter-sdks/...),
# then the flutter on PATH (with a warning if its version differs).
PINNED=$(sed -n "s/^  FLUTTER_VERSION: '\(.*\)'/\1/p" .github/workflows/ci.yml | head -1)
if [[ -z "${FLUTTER_BIN:-}" ]]; then
  for root in "/c/flutter-sdks" "$HOME/flutter-sdks"; do
    if [[ -x "$root/$PINNED/flutter/bin/flutter" ]]; then
      FLUTTER_BIN="$root/$PINNED/flutter/bin"
      break
    fi
  done
fi
FLUTTER_BIN="${FLUTTER_BIN:-$(dirname "$(command -v flutter)")}"
export PATH="$FLUTTER_BIN:$PATH"
DART="$FLUTTER_BIN/dart"

step() { printf '\n\033[1;34m▶ %s\033[0m\n' "$1"; }
warn() { printf '\033[1;33m⚠ %s\033[0m\n' "$1"; }
fail() { printf '\033[1;31m✖ %s\033[0m\n' "$1"; exit 1; }

ACTIVE=$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([^ ]*\).*/\1/p' | head -1)
if [[ "$ACTIVE" != "$PINNED" ]]; then
  warn "Flutter $ACTIVE is active but CI pins $PINNED. Install it under C:/flutter-sdks/$PINNED/flutter (or set FLUTTER_BIN) for identical results."
fi

step "Dependencies (lockfile enforced, Flutter $ACTIVE)"
flutter pub get --enforce-lockfile >/dev/null \
  || fail "pubspec.lock doesn't match Flutter $ACTIVE. Use Flutter $PINNED (pinned in .github/workflows/ci.yml)."

if [[ "${1:-}" != "--fast" ]]; then
  step "Generated code up to date"
  "$DART" run build_runner build >/dev/null
  "$DART" run drift_dev make-migrations >/dev/null
  git diff --quiet -- lib test drift_schemas \
    || fail "Generated code changed: review and commit it (git diff lib test drift_schemas)."
  untracked=$(git ls-files --others --exclude-standard -- lib test drift_schemas)
  [[ -z "$untracked" ]] || fail "Generated files are not committed: $untracked"
fi

step "Formatting"
files=$(git ls-files 'lib/*.dart' 'test/*.dart' 'integration_test/*.dart' \
  | grep -v -E '\.g\.dart$|\.freezed\.dart$|\.steps\.dart$|^test/generated_migrations/' || true)
if [[ -n "$files" ]]; then
  # In batches: on Windows one command with every file is too long once the
  # list passes about 8000 characters.
  printf '%s\n' $files | xargs -n 100 "$DART" format --output=none --set-exit-if-changed \
    || fail "Run: dart format lib test"
fi

step "Static analysis"
flutter analyze || fail "Fix the analyzer findings above."

step "No databases or secret files tracked"
# Same list as ci.yml.
bad=$(git ls-files | grep -E -i '\.(sqlite3?|db|db-wal|db-shm|sqlite-wal|sqlite-shm)$|(^|/)\.env(\.|$)|\.(pem|p12|pfx|keystore|jks)$' || true)
[[ -z "$bad" ]] || fail "Untrack these files: $bad"

if command -v gitleaks >/dev/null 2>&1; then
  step "Secret scan (gitleaks)"
  gitleaks detect --no-banner --redact || fail "gitleaks found possible secrets."
fi

step "Tests"
flutter test || fail "Tests failed."

printf '\n\033[1;32m✔ All checks passed\033[0m\n'
