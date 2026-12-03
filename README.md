# Logistics Manager

Track packages from **UPS, Canada Post, USPS, FedEx and DHL** in one app, on **Android** and **Windows**, and keep your devices in step over Wi‑Fi — no account, no cloud.

## Download

Releases are on the [Releases page](../../releases):

| Build | Where it comes from | Android app ID |
| --- | --- | --- |
| **Production** `v<series>.N` | every merge to `main` | `ca.wallacenet.logistics_manager` |
| **Dev** `v<series>.N-dev` (prerelease) | every merge to `dev` | `ca.wallacenet.logistics_manager.dev` |

The dev build installs as a separate app ("Logistics Manager (Dev)"), so both can live on one phone.
Each release has an Android `.apk` and a Windows `.zip` (extract it and run `logistics_manager.exe`).

## Setting up

### 1. Carrier credentials (once per device)

Each carrier gives out free API credentials from its developer site. Add the ones for the carriers you use under **Settings → Carrier API credentials**. They are stored only on that device and are never synced.

| Carrier | Where to get credentials | What you enter |
| --- | --- | --- |
| UPS | developer.ups.com — create an app, add the Tracking API | Client ID, Client secret |
| Canada Post | canadapost.ca/cpo/mc/business/productsservices/developers — get a Developer Program key | API key, API secret |
| USPS | developers.usps.com — create an app (Tracking API) | Consumer key, Consumer secret |
| FedEx | developer.fedex.com — create a project (Track API) | API key, Secret key |
| DHL | developer.dhl.com — Shipment Tracking – Unified | API key |

The carrier is detected from the tracking number's format; if several carriers share a format you can choose.

### 2. Checking, notifications and the Windows tray

Under **Settings → Checking and notifications**:

- **Check packages every** 5 minutes to 12 hours. Packages another synced device checked recently are skipped, so two devices don't both ask the carrier.
- **Notify me when a package changes state** (e.g. in transit → out for delivery → delivered). A notification appears on every device that sees the change, whether it looked the package up itself or heard about it over Wi‑Fi sync.
- **Windows:** *Minimise to the system tray* (closing or minimising hides the window; the app keeps checking and syncing; right-click the tray icon for *Open / Check now / Quit*) and *Start with Windows* (starts hidden in the tray at sign-in).
- **Android:** checks also run in the background through Android's WorkManager. Android never runs these more often than every 15 minutes and may delay them to save battery. Allow notifications when asked.

### 3. Wi‑Fi sync

1. On the first device: **Settings → Wi‑Fi sync**, tap the dice to generate a **sync code**, press **Save**.
2. On every other device: type the same code, press **Save**.

From then on, whenever two devices with the same code are on the same Wi‑Fi network and the app is open, they find each other and merge their packages automatically. Edits, new packages, deletions and refreshed tracking all flow both ways; if both sides changed the same package, the most recent change wins. Package lists are stored locally on each device.

How it works and its limits:

- Devices announce themselves with a small UDP broadcast and exchange packages over a direct HTTP connection. Every message is HMAC‑signed with a key derived from the sync code, so devices without the code are ignored and can't read or inject packages. The traffic is **signed, not encrypted** — it's tracking numbers and names on your own network. Don't use a guest network you don't trust.
- Sync only happens while the app is open on both devices. It does not run in the background.
- Some routers ("AP/client isolation", most guest networks) block devices from seeing each other; sync won't work there.
- On Windows, allow the app through the firewall on a private network when prompted.

## Updating

The app checks GitHub Releases at startup and every 6 hours (switch off or **Check now** under Settings → Updates) and offers a newer build **of its own channel**: production follows production releases, dev follows dev prereleases.

- **Android:** downloads the APK, verifies its checksum and opens the system installer. The first time, Android asks you to allow Logistics Manager to install apps. An update only installs over the existing app if both are signed with the same key.
- **Windows:** downloads and verifies the zip, then replaces the app's files and restarts. The app's folder must be writable (not `Program Files`).

Builds made locally or in a pull request don't know which release they came from, so they don't offer updates.

## Development

Flutter (stable). Android and Windows targets.

```
flutter pub get
flutter analyze
flutter test
flutter run -d windows   # or an Android device
```

Windows builds need a Windows machine (or the CI runner). The Android APK builds anywhere with the Android SDK.

Layout: `lib/carriers/` one adapter per carrier plus format detection; `lib/data/` storage, settings, refresh; `lib/sync/` discovery and sync; `lib/ui/` screens.

## CI/CD

See [CLAUDE.md](CLAUDE.md#shipping-branch-pr-ci-merge). In short: branch from `dev`, open a PR (CI builds and tests, publishes nothing), merge to `dev` for a dev prerelease, and merge `dev` into `main` for a production release.
