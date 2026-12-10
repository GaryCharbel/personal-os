#!/usr/bin/env bash
# Runs the same quality gates as CI, locally. Usage: scripts/check.sh [--fast]
#   --fast  skips regenerating code (use when you didn't touch annotated code)
set -euo pipefail
cd "$(dirname "$0")/.."

# Use Flutter's bundled Dart (a different standalone Dart SDK may be on PATH).
FLUTTER_BIN="$(dirname "$(command -v flutter)")"
DART="$FLUTTER_BIN/dart"

step() { printf '\n\033[1;34m▶ %s\033[0m\n' "$1"; }
fail() { printf '\033[1;31m✖ %s\033[0m\n' "$1"; exit 1; }

step "Dependencies"
flutter pub get >/dev/null

if [[ "${1:-}" != "--fast" ]]; then
  step "Generated code up to date"
  "$DART" run build_runner build >/dev/null
  "$DART" run drift_dev make-migrations >/dev/null
  git diff --quiet -- lib test drift_schemas \
    || fail "Generated code changed — review and commit it (git diff lib test drift_schemas)."
fi

step "Formatting"
files=$(git ls-files 'lib/*.dart' 'test/*.dart' 'integration_test/*.dart' \
  | grep -v -E '\.g\.dart$|\.freezed\.dart$|^test/generated_migrations/' || true)
"$DART" format --output=none --set-exit-if-changed $files \
  || fail "Run: dart format lib test"

step "Static analysis"
flutter analyze || fail "Fix the analyzer findings above."

step "No databases or secret files tracked"
bad=$(git ls-files | grep -E -i '\.(sqlite3?|db|db-wal|db-shm)$|(^|/)\.env(\.|$)|\.(pem|p12|pfx)$' || true)
[[ -z "$bad" ]] || fail "Untrack these files: $bad"

step "Tests"
flutter test || fail "Tests failed."

printf '\n\033[1;32m✔ All checks passed\033[0m\n'
