#!/usr/bin/env bash
# Applies .github/rulesets/protected-branches.json to the GitHub repo
# (creates it, or updates the existing ruleset with the same name).
# Needs GitHub Pro (or a public repo) for private repositories.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="${1:-GaryCharbel/personal-management}"
file=.github/rulesets/protected-branches.json
name=$(python -c "import json;print(json.load(open('$file'))['name'])")
if ! list=$(gh api "repos/$repo/rulesets" 2>&1); then
  echo "✖ GitHub refused: $list" >&2
  echo "  Rulesets on a private repo need GitHub Pro (github.com/settings/billing) or a public repo." >&2
  exit 1
fi
existing=$(printf '%s' "$list" | python -c "import json,sys;print(next((str(r['id']) for r in json.load(sys.stdin) if r['name']=='$name'),''))")
if [[ -n "$existing" ]]; then
  gh api -X PUT "repos/$repo/rulesets/$existing" --input "$file" >/dev/null
  echo "✔ Updated ruleset '$name' (#$existing) on $repo"
else
  gh api -X POST "repos/$repo/rulesets" --input "$file" >/dev/null
  echo "✔ Created ruleset '$name' on $repo"
fi
gh api "repos/$repo/rules/branches/main" --jq '.[].type' | sed 's/^/  main rule: /'
