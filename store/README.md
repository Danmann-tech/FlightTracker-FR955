# Connect IQ Store submission kit

Everything needed to list Flight Tracker in the Connect IQ Store, first as a beta.

| File | Use |
|---|---|
| [`listing.md`](listing.md) | name, category, price, short and full description, what's new, permissions, links |
| [`UPLOAD.md`](UPLOAD.md) | step-by-step upload with every dashboard field |
| `upload/*.txt` | paste-ready plain text (title, short description, description, what's new) |
| [`disclaimer.md`](disclaimer.md) | full disclaimer (the app shows a short version on first launch and under Menu › About) |
| [`privacy.md`](privacy.md) | privacy notice to publish (the store needs a link to your own notice) |
| `assets/icon-500.png` | store app icon: 500 × 500, sRGB, no transparency, no text, no Garmin branding |
| `assets/icon-128-mip.png` | optional on-device store icon: 128 × 128, 64-colour MIP palette |
| `assets/hero-1440x720.png` | hero (cover) image, 1440 × 720, no text outside the watch screens (so one image for all languages) |
| `assets/screenshots/` | 17 screens at device size (260 × 260) and @2x (520 × 520), including the phone screens |
| [`make_assets.py`](make_assets.py) | rebuilds all images from the mock-up (`tools/zonepack/.venv/bin/python store/make_assets.py`) |

Sizes for the icons and the hero image are from Garmin's Connect IQ brand guidelines
(developer.garmin.com/brand-guidelines/connect-iq/). The store dashboard shows any other limits
when you upload.

## Upload
Step by step, with every field: [UPLOAD.md](UPLOAD.md). Paste-ready plain text is in `upload/`
(made from `listing.md` by `python3 store/make_texts.py`).

Links used in the listing: project https://github.com/Danmann-tech/FlightTracker-FR955, privacy notice
`store/privacy.md` in that repository, support through its Issues page. Push the repository before the
listing goes live so they work.

**Screenshots:** rendered from the approved mock-ups with demo values, not captured from the app.
Before a public release, replace them with screenshots of the real app.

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
