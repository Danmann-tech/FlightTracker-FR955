#!/usr/bin/env bash
# Builds a zone pack and lays it out for GitHub Pages (used by
# .github/workflows/build-pack.yml; also runs locally for testing).
#
# Environment:
#   ORIGIN, DEST        airport codes (3–4 letters/digits), required
#   VIA                 waypoints separated by spaces: airport codes or lat,lon (optional)
#   DATE                flight date YYYY-MM-DD (optional, default today UTC)
#   WIDTH_KM            corridor width (optional, default 300)
#   PACK_TOKEN          the unlisted folder name for the pack, required (keep it secret)
#   OPENAIP_API_KEY     optional; without it restricted areas are left out
#   GITHUB_REPOSITORY   owner/repo, to print the pack URL (set by GitHub Actions)
#   SITE_DIR            output folder (default: _site at the repository root)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
site="${SITE_DIR:-$root/_site}"

fail() { echo "error: $*" >&2; exit 2; }

# Inputs come from a form: accept only the expected shapes.
code_re='^[A-Za-z0-9]{3,4}$'
point_re='^-?[0-9]{1,2}(\.[0-9]+)?,-?[0-9]{1,3}(\.[0-9]+)?$'
[[ "${ORIGIN:-}" =~ $code_re ]] || fail "origin must be an airport code like YSCB"
[[ "${DEST:-}" =~ $code_re ]] || fail "destination must be an airport code like YMML"
[[ "${PACK_TOKEN:-}" =~ ^[A-Za-z0-9_-]{16,64}$ ]] || fail "set PACK_TOKEN (16–64 letters, digits, - or _)"
args=(build --origin "$ORIGIN" --dest "$DEST")
for v in ${VIA:-}; do
  [[ "$v" =~ $code_re || "$v" =~ $point_re ]] || fail "waypoint '$v' must be an airport code or lat,lon"
  args+=(--via "$v")
done
if [[ -n "${DATE:-}" ]]; then
  [[ "$DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || fail "date must look like 2026-12-08"
  args+=(--date "$DATE")
fi
if [[ -n "${WIDTH_KM:-}" ]]; then
  [[ "$WIDTH_KM" =~ ^[0-9]{2,4}$ ]] || fail "corridor width must be a number of km"
  args+=(--width-km "$WIDTH_KM")
fi
[[ -n "${OPENAIP_API_KEY:-}" ]] || args+=(--no-openaip)

cd "$here"
adv=advisories.yaml
if [[ ! -f "$adv" ]]; then
  echo "warning: advisories.yaml not found, using the EXAMPLE file (not real advisories)" >&2
  adv=advisories.example.yaml
fi
mkdir -p out
rm -f out/pack*.json
zonepack "${args[@]}" --advisories "$adv" --out out/pack.json

# Publish into the site folder under the token (the tool keeps the URL stable).
tokfile="$(mktemp)"
trap 'rm -f "$tokfile"' EXIT
printf '%s\n' "$PACK_TOKEN" > "$tokfile"
base="https://example.invalid"
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
  owner="$(printf '%s' "${GITHUB_REPOSITORY%%/*}" | tr '[:upper:]' '[:lower:]')"
  repo="${GITHUB_REPOSITORY#*/}"
  base="https://$owner.github.io/$repo"
fi
mkdir -p "$site"
url="$(zonepack publish --pack out/pack.json --site-dir "$site" --base-url "$base" --token-file "$tokfile" | grep -o 'https://[^ ]*pack.json' | head -1)"
# All active advisory zones, public, for the phone app to build packs itself (no token needed).
zonepack zones --advisories "$adv" --out "$site/zones.json"
echo "Pack URL: $url"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### Zone pack built: $ORIGIN → $DEST"
    echo
    echo "Pack URL (same every time): \`$url\`"
    echo
    echo "On the watch, with the phone connected: hold UP › **Download zones**."
  } >> "$GITHUB_STEP_SUMMARY"
fi
