# Hosting the zone pack on GitHub Pages

**Easier:** build and publish from your phone with GitHub Actions, as described in [hosting-actions.md](hosting-actions.md).
This page describes building on your computer and publishing by hand.

The watch fetches the pack over HTTPS through the Garmin Connect app on your
phone. GitHub Pages serves `.json` as `application/json`, which is what the
watch's JSON request expects.

**Privacy:** a public Pages site is readable by anyone who has the URL. The pack
goes under a long random path that isn't linked from anywhere, and `robots.txt`
asks search engines to stay away. That makes it unlisted, not secret. Don't put
anything in the pack you wouldn't want seen. It contains your route and the
advisories, nothing else.

## One-time setup
1. Create a new **public** repository on GitHub, e.g. `flight-packs`. (Pages on a
   private repository needs a paid plan.)
2. Clone it next to this project:
   ```bash
   git clone https://github.com/<you>/flight-packs.git ../flight-packs
   ```
3. In the repository on GitHub, go to **Settings › Pages**. Under *Source*, choose
   *Deploy from a branch*, then branch `main`, folder `/ (root)`.

## Each trip
```bash
cd tools/zonepack
.venv/bin/zonepack build --origin EGLL --dest VHHH
.venv/bin/zonepack publish --site-dir ../../../flight-packs --base-url https://<you>.github.io/flight-packs
cd ../../../flight-packs && git add -A && git commit -m "pack" && git push
```
`publish` copies the index `pack.json` and its parts, and prints the URL of the index. The random part is kept in
`tools/zonepack/.zonepack-token`, so the URL stays the same from trip to trip and
you only enter it in the app settings once. Delete that file to get a new URL.

Pages usually updates within a minute. Open the URL in a browser to check it
before you leave, then on the watch choose **Menu › Download zones** while the
phone is connected.

## Any other static host
Anything that serves a file over HTTPS with `Content-Type: application/json`
works (Netlify, Cloudflare Pages, an S3 bucket, your own server). Upload
`pack.json` and put its URL in the app settings.
