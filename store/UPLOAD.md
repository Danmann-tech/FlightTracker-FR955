# Uploading Flight Tracker to the Connect IQ Store

Everything to paste or upload, in the order the developer dashboard asks for it. Field names in
the dashboard may differ slightly; it shows its own limits when you upload.

## 0. Before you start
- [ ] **Push the project to GitHub** as `Danmann-tech/FlightTracker-FR955` (public), so the links in the
      listing work: project page, `store/privacy.md` (privacy notice), Issues (support).
      Steps: `docs/hosting-actions.md` § 1. Turn on Issues (repository › Settings › Features).
- [ ] **Delete the old beta** in the dashboard (it was signed with a key you no longer have).
- [ ] **Back up your signing key** `~/Developer/keys/developer_key.der` (and `.pem`) somewhere safe and
      private, for example a password manager or an encrypted USB stick. Every future update must be
      signed with it. Never commit it.

## 1. Build the package
The app id in `watch/manifest.xml` is new (`578a7bf8…`), so this uploads as a new app. In Terminal:

```bash
export PATH="$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262/bin:$PATH"
```

```bash
cd ~/Developer/FlightTracker-FR955/watch && monkeyc -e -f monkey.jungle -o bin/FlightTracker.iq -y ~/Developer/keys/developer_key.der -w -r
```

Result: `watch/bin/FlightTracker.iq`.

## 2. Dashboard: upload
apps.garmin.com › Developer › **Upload an app**.

| Field | Value |
|---|---|
| App file | `watch/bin/FlightTracker.iq` |
| Beta app | ✔ for the first upload (only you can install it). Upload again without it when you're ready to publish. |
| Version | `1.0.0` |

## 3. Dashboard: listing (paste from `store/upload/`)
| Field | Paste |
|---|---|
| Title | `upload/title.txt` – Flight Tracker – for passengers |
| Short description / summary (if asked) | `upload/short-description.txt` |
| Description | `upload/description.txt` (3,508 characters, plain text) |
| What's new | `upload/whats-new.txt` – First release. |
| Category | Travel (or Navigation, whichever the dashboard offers) |
| Price | Free |
| Website | https://github.com/Danmann-tech/FlightTracker-FR955 |
| Privacy policy URL | https://github.com/Danmann-tech/FlightTracker-FR955/blob/main/store/privacy.md |
| Support | https://github.com/Danmann-tech/FlightTracker-FR955/issues |
| Developer name | your real name or an alias that doesn't impersonate anyone |

The text files are made from `listing.md` by `python3 store/make_texts.py`; edit `listing.md`, then rerun it.

## 4. Dashboard: images (`store/assets/`)
| Field | File |
|---|---|
| App icon | `icon-500.png` (500 × 500, no transparency, no text) |
| Device store icon (if asked) | `icon-128-mip.png` |
| Cover / hero image | `hero-1440x720.png` |
| Screenshots | from `screenshots/`, the `@2x` versions (520 × 520) if it accepts them, else the 260 × 260 ones. Suggested order, first 8 if there's a limit: `01-main`, `06-cities`, `03-track`, `04-alert-ahead`, `09-local-time`, `10-progress`, `15-phone-gps`, `11-you`, then `02-next-zone`, `07-landmarks`, `08-position`, `16-pack-from-phone`, `13-setup`, `14-summary`, `05-alert-entry`, `12-gps-lost`, `17-phone-gps-lost`. |

The screenshots are rendered from the approved mock-ups with demo values. Before a public (non-beta)
release, replace them with captures from the real app (Connect IQ simulator › File › Save Screenshot,
or the watch), so the listing stays accurate.

## 5. Permissions
The store shows the permissions from the manifest. Why each is needed is in `listing.md` › Permissions,
in case a reviewer asks.

## 6. After upload
1. Wait for the validation and the review email.
2. Install the beta from the Connect IQ Store app on your phone, open Garmin Connect › your watch ›
   Connect IQ apps › Flight Tracker › Settings to check the settings page.
3. If you use the iPhone companion: its `WatchApp.id` already matches the new app id.
4. When you're happy, upload the same `.iq` again without "Beta" to publish.

## What reviewers may raise
See `store/README.md` › Review: the WARNING text (included word for word), "safety awareness" apps,
SpO2 as information only, battery use, third-party data licences (OpenAIP is non-commercial: keep it free).
