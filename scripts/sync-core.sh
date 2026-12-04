#!/usr/bin/env bash
# Vendor Numara's calculation engine (src/js/core) at a pinned commit, plus its default settings,
# and pin the engine's npm dependencies to the versions Numara uses at that commit.
# Usage: scripts/sync-core.sh [commit]   (default: the commit in vendor/numara-core/COMMIT)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/vendor/numara-core"
REPO="https://github.com/bornova/numara-calculator"
COMMIT="${1:-$(cat "$DEST/COMMIT" 2>/dev/null)}"
[ -n "$COMMIT" ] || { echo "usage: $0 <commit>" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

git clone -q --filter=blob:none "$REPO" "$TMP/numara"
git -C "$TMP/numara" checkout -q "$COMMIT"
FULL="$(git -C "$TMP/numara" rev-parse HEAD)"

rm -rf "$DEST"
mkdir -p "$DEST"
cp "$TMP/numara/src/js/core/"*.js "$DEST/"
cp "$TMP/numara/LICENSE" "$DEST/LICENSE"
echo "$FULL" > "$DEST/COMMIT"

# A few tables live in browser-only app modules; copy just those objects out.
extract() { # <source file> <const name> <dest file>
  node -e '
    const fs = require("fs")
    const [file, name, dest, rel] = process.argv.slice(1)
    const src = fs.readFileSync(file, "utf8")
    const m = src.match(new RegExp("(?:export )?const " + name + " = [\\[{][\\s\\S]*?\\n[\\]}]\\n"))
    if (!m) { console.error(name + " not found in " + rel); process.exit(1) }
    const body = m[0].replace(/^(?:export )?const/, "export const")
    fs.writeFileSync(dest, "// Copied from Numara " + rel + " by scripts/sync-core.sh\n" + body)
  ' "$TMP/numara/$1" "$2" "$DEST/$3" "$1"
}
extract src/js/state/appState.js DEFAULT_SETTINGS defaultSettings.js
extract src/js/calc/currencies.js DEFAULTS currencyDefaults.js
extract src/js/editor/constants.js keywords hintKeywords.js

# The engine imports these; use Numara's versions, exactly.
node -e '
  const fs = require("fs")
  const numara = JSON.parse(fs.readFileSync(process.argv[1], "utf8"))
  const ours = JSON.parse(fs.readFileSync(process.argv[2], "utf8"))
  const all = { ...numara.dependencies, ...numara.devDependencies }
  ours.dependencies = {}
  for (const dep of ["@formulajs/formulajs", "luxon", "mathjs", "nerdamer-prime"]) {
    if (!all[dep]) { console.error("missing in Numara package.json: " + dep); process.exit(1) }
    ours.dependencies[dep] = all[dep].replace(/^[\^~]/, "")
  }
  fs.writeFileSync(process.argv[2], JSON.stringify(ours, null, 2) + "\n")
  console.log("dependencies:", ours.dependencies)
' "$TMP/numara/package.json" "$ROOT/package.json"

echo "Vendored Numara core at $FULL into vendor/numara-core."

# Install the pinned versions, rebuild dist/, and check the extracted tables and core exports still fit.
cd "$ROOT"
npm install --ignore-scripts --loglevel=error --no-fund --no-audit # no install scripts: nothing needs them
npm run build
npm test
