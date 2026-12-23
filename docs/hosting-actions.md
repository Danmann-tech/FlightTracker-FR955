# Building the zone pack from your phone (GitHub Actions)

Once this is set up, preparing a flight takes about two minutes on your iPhone, with no computer:

1. Open the **GitHub** app (or github.com in Safari) › your repository › **Actions** ›
   **Build zone pack** › **Run workflow**.
2. Fill in From (e.g. `YSCB`), To (e.g. `YMML`), the flight date, and optionally waypoints
   (airport codes or `lat,lon`, separated by spaces). Tap **Run workflow**.
3. Wait for the green tick (about 1–3 minutes; the first run downloads map data and takes longer).
4. On the watch, with the phone connected: open Flight Tracker, hold **UP** › **Download zones**.

The pack URL never changes, so you enter it in the watch app's settings only once.

## One-time setup (on a computer)

**1. Put the project on GitHub.** Create a new repository on github.com (for example
`FlightTracker-FR955`), without a README. Then, in Terminal:

```bash
cd ~/Developer/FlightTracker-FR955
git remote add origin https://github.com/YOUR-GITHUB-NAME/FlightTracker-FR955.git
git push -u origin main
```

GitHub Pages is free for **public** repositories. A private repository needs a paid GitHub plan
for Pages. A public repository shows the code and your `advisories.yaml`, but not your routes:
the route is only in the published pack, under an unlisted path.

**2. Turn on Pages from Actions:** repository › **Settings › Pages** › *Source*: **GitHub Actions**.

**3. Add the secrets:** repository › **Settings › Secrets and variables › Actions** › **New repository secret**:

| Name | Value |
|---|---|
| `PACK_TOKEN` | the unlisted folder name for your pack. To keep your current path, use the contents of `tools/zonepack/.zonepack-token`. Otherwise use any random 16–64 letters, digits, `-` or `_`. |
| `OPENAIP_API_KEY` | optional: your OpenAIP API key. Without it, restricted, prohibited and danger areas are left out. |

**4. Commit your advisories.** The workflow reads `tools/zonepack/advisories.yaml` from the
repository (if it's missing, it uses the example file and warns). After editing it:

```bash
git add tools/zonepack/advisories.yaml && git commit -m "Update advisories" && git push
```

On the phone, you can also edit it in the GitHub app or on github.com. Update it from the
official EASA/FAA pages before a trip.

**5. Run the workflow once** (step 1 at the top). The run's summary page shows the pack URL:
`https://your-github-name.github.io/FlightTracker-FR955/<PACK_TOKEN>/pack.json`.
Put it in the watch app's settings in Garmin Connect (Flight Tracker › Settings › Zone pack URL).

## What the workflow does
`.github/workflows/build-pack.yml` installs the zone pack tool and runs `tools/zonepack/ci_build.sh`.
The script checks the inputs, builds the pack (`zonepack build`), and lays it out under
`<PACK_TOKEN>/`. GitHub then publishes that folder as the Pages site. Each run replaces the previous pack.
Downloaded map data is cached between runs.

You can test the script on your Mac:
```bash
cd ~/Developer/FlightTracker-FR955
PATH="$PWD/tools/zonepack/.venv/bin:$PATH" ORIGIN=YSCB DEST=YMML PACK_TOKEN=$(cat tools/zonepack/.zonepack-token) bash tools/zonepack/ci_build.sh
```
The result is in `_site/`.

## Advisories for the iPhone app (zones.json)

The iPhone app builds packs itself and needs only the advisory zones. Every pack build also writes
`zones.json` at the site root (`https://<user>.github.io/<repo>/zones.json`, public, no token). The
**Publish advisories** workflow (`.github/workflows/publish-zones.yml`) rebuilds it whenever
`tools/zonepack/advisories.yaml` changes on `main`, or when you run it by hand (Actions › Publish
advisories › Run workflow). Pages replaces the whole site on each deploy, so that workflow copies the
live trip pack back in (it has the `PACK_TOKEN` secret). To try it locally:
```bash
PATH="$PWD/tools/zonepack/.venv/bin:$PATH" SITE_DIR=/tmp/site bash tools/zonepack/ci_zones.sh
```
