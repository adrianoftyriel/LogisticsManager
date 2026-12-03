# Working on Logistics Manager with Claude

Flutter app (Android + Windows) that tracks UPS, Canada Post, USPS, FedEx and DHL
packages and syncs devices over the local network. See `README.md` for what it does.

## Build, test and lint locally

Flutter lives in `~/flutter` (add `~/flutter/bin` to `PATH`). The Android SDK is `~/android-sdk`.

```
export PATH=$HOME/flutter/bin:$PATH ANDROID_HOME=$HOME/android-sdk
flutter pub get
flutter analyze
flutter test
flutter build apk --debug        # Android; Windows can only be built on Windows/CI
```

Run `flutter analyze` and `flutter test` before pushing: they are what CI runs first.
This Flutter version imports Material from `package:material_ui/material_ui.dart`.

## Shipping: branch, PR, CI, merge

Two long-lived branches, **`dev`** and **`main`**. Both publish when merged into.

1. Branch from `dev`; merge `origin/dev` in before pushing.
2. Open a PR into `dev`. `ci.yml` builds (Android + Windows), analyzes and tests, and **publishes nothing**.
3. Merge to `dev`: `ci.yml` publishes a **`v<series>.N-dev` prerelease** (APK + Windows zip).
   The dev Android build is a separate app (`…logistics_manager.dev`).
4. To release, open a PR `dev` → `main`. Merging runs `release.yml`, which publishes the
   production **`v<series>.N` release** (marked latest, with permanent-name copies
   `LogisticsManager.apk` / `LogisticsManager-windows-x64.zip`).

**Merging to `main` is a release for everyone — confirm with the user first.**
Never merge to `main` on your own initiative.

All build logic is in `.github/workflows/build.yml`; `ci.yml` and `release.yml` only choose
the channel and whether to publish.

## Version numbers

`version.properties` holds `lmVersionSeries` (e.g. `0.1`). A published build is
`<series>.<run number + lmVersionRunOffset>`; the tag and the app inside it are both stamped from the
same file. **Only bump the series when the user asks** ("bump the version series", "open the 0.2
series"): edit `lmVersionSeries`, commit on a branch off `dev`, PR it. The N part rises on its own
with every CI run. Never change `lmVersionRunOffset`.

## Signing

Release APKs are signed with a key kept in repository secrets (`LM_KEYSTORE_BASE64`,
`LM_KEYSTORE_PASSWORD`, `LM_KEY_ALIAS`, `LM_KEY_PASSWORD`). Without them (forks, local builds) the
debug key is used, and such APKs can't be installed over a differently signed one. The keystore
must never be committed (`*.jks` is ignored).

## Sync design (read before changing `lib/sync/` or the store)

- Package `id` is the normalised tracking number, so the same package added on two devices is one.
- Merge is last-write-wins on `updatedAt`; deletes are tombstones (`deleted: true`). Every
  mutation in `PackageStore` must stamp a strictly newer `updatedAt`.
- Discovery is a UDP broadcast beacon (port 47321) carrying a group tag derived from the sync
  code; sync is `POST /sync` with HMAC-signed request and response. API keys never sync.

## Background work, notifications, updates (read before changing them)

- `lib/notify/notifier.dart` `StatusWatcher` listens to the store and notifies on any status change,
  wherever it came from (own lookup, Android background worker, sync). It ignores packages never yet
  looked up. Code that merges data another component already announced must use `watcher.silently(...)`.
- Android background checks run in `lib/background.dart` (WorkManager, its own isolate, shares the
  JSON files with the foreground app; `PackageStore.mergeFromDisk` reconciles on resume).
- Poll age: `refreshActive(maxAge:)` skips packages whose synced `lastChecked` is recent.
- Updater (`lib/update/updater.dart`): channel-matched, from GitHub Releases. Android installs through
  the `installer` MethodChannel in `MainActivity.kt` + FileProvider; Windows swaps files with a
  PowerShell script after exit. Tag/asset naming in `build.yml` is part of its contract
  (`LogisticsManager-<tag>.apk`, `...-windows-x64.zip`, tag `v<series>.<n>[-dev]`).
- Windows tray/autostart: `lib/platform/windows_shell.dart`; the runner (`flutter_window.cpp`) skips
  its auto-show when launched with `--minimized`. `window_manager` and `tray_manager` are pinned to
  0.5.x on purpose: 0.7+/0.9+ moved to a new native layer.
