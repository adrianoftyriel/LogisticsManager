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

### 2. Wi‑Fi sync

1. On the first device: **Settings → Wi‑Fi sync**, tap the dice to generate a **sync code**, press **Save**.
2. On every other device: type the same code, press **Save**.

From then on, whenever two devices with the same code are on the same Wi‑Fi network and the app is open, they find each other and merge their packages automatically. Edits, new packages, deletions and refreshed tracking all flow both ways; if both sides changed the same package, the most recent change wins. Package lists are stored locally on each device.

How it works and its limits:

- Devices announce themselves with a small UDP broadcast and exchange packages over a direct HTTP connection. Every message is HMAC‑signed with a key derived from the sync code, so devices without the code are ignored and can't read or inject packages. The traffic is **signed, not encrypted** — it's tracking numbers and names on your own network. Don't use a guest network you don't trust.
- Sync only happens while the app is open on both devices. It does not run in the background.
- Some routers ("AP/client isolation", most guest networks) block devices from seeing each other; sync won't work there.
- On Windows, allow the app through the firewall on a private network when prompted.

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
