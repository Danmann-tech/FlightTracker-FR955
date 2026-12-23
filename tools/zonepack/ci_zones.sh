#!/usr/bin/env bash
# Builds zones.json for GitHub Pages and copies the live trip pack (if any) into the same
# site, so publishing advisories doesn't remove it (used by publish-zones.yml).
#
# Environment:
#   PACK_TOKEN          the pack's unlisted folder name (optional: without it no pack is kept)
#   GITHUB_REPOSITORY   owner/repo (set by GitHub Actions)
#   SITE_DIR            output folder (default: _site at the repository root)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
site="${SITE_DIR:-$root/_site}"
cd "$here"
adv=advisories.yaml
[[ -f "$adv" ]] || adv=advisories.example.yaml
mkdir -p "$site"
touch "$site/.nojekyll"
printf 'User-agent: *\nDisallow: /\n' > "$site/robots.txt"
zonepack zones --advisories "$adv" --out "$site/zones.json"

if [[ -n "${PACK_TOKEN:-}" && -n "${GITHUB_REPOSITORY:-}" ]]; then
  [[ "$PACK_TOKEN" =~ ^[A-Za-z0-9_-]{16,64}$ ]] || { echo "error: PACK_TOKEN has the wrong form" >&2; exit 2; }
  owner="$(printf '%s' "${GITHUB_REPOSITORY%%/*}" | tr '[:upper:]' '[:lower:]')"
  base="https://$owner.github.io/${GITHUB_REPOSITORY#*/}/$PACK_TOKEN"
  dir="$site/$PACK_TOKEN"
  mkdir -p "$dir"
  if curl -sSf -m 30 -o "$dir/pack.json" "$base/pack.json"; then
    python3 - "$dir" "$base" <<'PY'
import json, subprocess, sys
d, base = sys.argv[1], sys.argv[2]
ix = json.load(open(f"{d}/pack.json"))
names = list(ix.get("parts", [])) + ([ix["map"]] if ix.get("map") else [])
for n in names:
    if "/" in n or not n.endswith(".json"):
        raise SystemExit(f"unexpected file name in pack: {n}")
    subprocess.run(["curl", "-sSf", "-m", "60", "-o", f"{d}/{n}", f"{base}/{n}"], check=True)
print(f"kept the current pack: {len(names) + 1} files")
PY
  else
    echo "no live pack to keep"
    rmdir "$dir" 2>/dev/null || true
  fi
fi
