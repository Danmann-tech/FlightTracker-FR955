# Connect IQ Store submission kit

Everything needed to list Flight Tracker in the Connect IQ Store, first as a beta.

| File | Use |
|---|---|
| [`listing.md`](listing.md) | name, category, price, short and full description, what's new, permissions |
| [`disclaimer.md`](disclaimer.md) | full disclaimer (the app shows a short version on first launch and under Menu › About) |
| [`privacy.md`](privacy.md) | privacy notice to publish (the store needs a link to your own notice) |
| `assets/icon-500.png` | store app icon: 500 × 500, sRGB, no transparency, no text, no Garmin branding |
| `assets/icon-128-mip.png` | optional on-device store icon: 128 × 128, 64-colour MIP palette |
| `assets/hero-1440x720.png` | hero (cover) image, 1440 × 720, no text outside the watch screens (so one image for all languages) |
| `assets/screenshots/` | 14 screens at device size (260 × 260) and @2x (520 × 520) |
| [`make_assets.py`](make_assets.py) | rebuilds all images from the mock-up (`tools/zonepack/.venv/bin/python store/make_assets.py`) |

Sizes for the icons and the hero image are from Garmin's Connect IQ brand guidelines
(developer.garmin.com/brand-guidelines/connect-iq/). The store dashboard shows any other limits
when you upload.

## Before you upload: fill in
- [ ] `<your project URL>`, `<your privacy notice URL>`, `<your support email or issue tracker URL>` in `listing.md`
- [ ] `<date of publication>` and `<your email address>` in `privacy.md`, then publish it (for example as a page on the same GitHub Pages site as the zone pack, or in the project's repository)
- [ ] Developer name in the dashboard: your real name or an alias that doesn't impersonate anyone (review guideline 4a)
- [ ] **Screenshots:** the images in `assets/screenshots/` are rendered from the approved mock-up with
      demo values, not captured from the app. Before a public release, replace them with screenshots
      of the real app (from the simulator's screenshot function or the watch). The store asks for an
      accurate description (guideline 4a).

## Build the package
```bash
cd watch
"$SDK/bin/monkeyc" -e -f monkey.jungle -o bin/FlightTracker.iq -y "$KEY" -w -r
```
Use **your own** developer key, and keep it: later updates must be signed with the same key.

## Upload as a beta
1. Connect IQ developer dashboard (apps.garmin.com › developer) › Upload an app › choose
   `FlightTracker.iq`, and mark it as a **beta** app.
2. After the file is validated, paste the texts from `listing.md` and add the images.
3. Install the beta from the store on your phone. Then the app's settings (pack URL etc.) work in Garmin Connect.

## Review: things to expect
From the Connect IQ App Review Guidelines (developer.garmin.com/connect-iq/app-review-guidelines/):
- **Aviation apps must include** the WARNING text. It's at the top of the description and on the first two disclaimer pages in the app, word for word.
- **"Safety awareness" apps** that could give a false sense of security may be rejected (1b). That's
  the main risk for the airspace notices. The listing and the app describe them as informational,
  dependent on your own data, and saying nothing about flight safety. Reviewers may still object.
  If they do, the app can ship with the notices off by default, or without them.
- **Medical:** heart rate and SpO2 are described as information only (1c).
- **Battery:** apps must not reduce battery life below expectations (2a). GPS for a whole flight uses a lot of battery,
  so the description says so, and the app shows a battery forecast.
- **Third-party data:** licences are listed in the description (3a). OpenAIP data is CC BY-NC
  (non-commercial), so keep the app free if you use OpenAIP.
- **Support:** state how users can reach you (2b).
