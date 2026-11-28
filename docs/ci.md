# iOS CI (unsigned IPA + Simulator)

[`.github/workflows/ios.yml`](../.github/workflows/ios.yml) builds two artifacts
on macOS:

| Artifact | Path | Purpose |
| :--- | :--- | :--- |
| `dngo-unsigned-<build>.ipa` | `build/ios/ipa/` | Unsigned device build. [AppDrop](https://docs.appdrop.app) re-signs it with each installer's Apple ID. |
| `dngo-simulator-<build>.zip` | `build/ios/` | Simulator `.app` (debug). Unzip and drag `Runner.app` into an iOS Simulator, or `xcrun simctl install booted Runner.app`. |

The IPA is **never signed in CI**. The runner needs no certificates, no
provisioning profiles and no Apple developer account — only the DartNative
license key, which is compiled into the app.

## Triggers

- **`workflow_dispatch`** — run it by hand. Optional `label` and `publish`
  inputs.
- **Push to `main`** — builds and publishes every merge.
- **Push a `v*` tag** — builds and publishes.
- **Pull request** — builds and uploads both artifacts, but does **not**
  publish to AppDrop.

The build number is `github.run_id`, so each run produces a build AppDrop
accepts as newer than the last.

## Required secrets

Add these under **Settings → Secrets and variables → Actions**.

| Secret | Required | What it is |
| :--- | :--- | :--- |
| `DN_LICENSE_KEY` | Yes (release) | Your `dnk_…` key from [dartpub.dev/framework](https://dartpub.dev/framework). Fork PRs cannot read secrets, so those builds warn and fall back to the free demo token. |
| `APPDROP_UPDATE_LINK` | Recommended | The app's **private update link** from AppDrop. When set, every build updates the same share link. When unset, AppDrop creates a new share link per run. |

### Getting the AppDrop update link

Publish once from your machine (or take the update link of an existing app):

```sh
npx appdrop build/ios/ipa/dngo-unsigned.ipa --json
```

The JSON contains `url` (the share link) and, for a new link, `manageUrl` and
`manageKey`. Save the **`manageUrl`** as the `APPDROP_UPDATE_LINK` secret. It
grants update access, so keep it private. `npx appdrop links` prints it again on
the machine that shared the app.

The workflow deliberately strips `manageUrl`/`manageKey` from the AppDrop
artifact: for a public repository, artifacts are downloadable by anyone, and
leaking the manage link would let others release builds to your link. If
`APPDROP_UPDATE_LINK` is not configured, a CI run can still create a new share
link, but that link has no saved update key — create the link locally once and
store its `manageUrl` as the secret before relying on CI updates.

## How the build works

```sh
# Device: unsigned release .app
dn build ios --release --no-codesign --build-number <n>

# Wrap it as Payload/Runner.app inside a .ipa
ditto -c -k --sequesterRsrc --keepParent build/ios/ipa/Payload dngo-unsigned-<n>.ipa

# Simulator: release mode is not supported, so debug
dn build ios --simulator --debug --build-number <n>
ditto -c -k --sequesterRsrc --keepParent build/ios/iphonesimulator/Runner.app dngo-simulator-<n>.zip
```

`dn build ipa --no-codesign` is **not** used: it creates an `.xcarchive` but
skips IPA export when codesigning is disabled. Building the device `.app` and
zipping `Payload/` ourselves produces the unsigned IPA AppDrop expects.

The repository depends on `native_bottomsheet` through
`path: ../dartnative_bottomsheet`, so the workflow clones
[`crazidev/native_bottomsheet`](https://github.com/crazidev/native_bottomsheet)
next to the checkout before `dn pub get`. Keep that in mind if you run the
build in another CI system.

## Caching

The workflow restores five caches before doing any work. The first cold run is
slow; later runs skip the ~900 MB DartNative SDK/engine download, most package
downloads, and usually `pod install`.

| Cache | Paths | Key | What it saves |
| :--- | :--- | :--- | :--- |
| DartNative SDK + engine | `~/zero` | `dn-sdk-<os>-<tarball sha256>` | The installer run and the first-run engine download (~900 MB). |
| Pub packages | `~/.pub-cache` | `dn-pub-<os>-<hash of pubspec.yaml, pubspec.lock, dn_plugins.lock>` | Downloading dependency tarballs. |
| CocoaPods specs | `~/.cocoapods`, `~/Library/Caches/CocoaPods` | `dn-pods-specs-<os>-<Podfile.lock hash>` | Fetching pod metadata when `pod install` does run. |
| Installed pods | `ios/Pods`, `ios/.symlinks`, `build/ios/pod_inputs.fingerprint` | `dn-pods-<os>-<sdk sha>-<native_bottomsheet commit>-<Podfile/lock/project/pubspec hash>` | `pod install` itself (~1 min for this plugin set). |
| npm | `~/.npm` | `dn-npm-<os>-<workflow file hash>` | Re-downloading the `appdrop` package for `npx`. |

### How the keys work

- The SDK key is the sha256 of the published `dn-sdk.tar.gz`, resolved from the
  `.sha256` sidecar before the cache is restored. An exact hit skips the
  installer entirely. A partial hit (a newer SDK) still reinstalls the tool but
  the installer keeps `~/zero/bin/cache`, which is where the engine lives.
- The pub key hashes the lockfiles, so a changed dependency produces a new key;
  `restore-keys` still reuses every unchanged tarball.
- The pod key includes every input the tool's own pod fingerprint hashes
  (`Podfile`, `Podfile.lock`, the Xcode project, the app pubspec, the SDK's
  podhelper and the plugin pubspecs). A stale entry can therefore only cause a
  cache miss — it can never make `dn build` skip a `pod install` it needed.
  `native_bottomsheet` is cloned from its default branch, so its commit is part
  of the key too.
- `Normalize pod timestamps` aligns `Podfile.lock`'s mtime with `Podfile`'s.
  CocoaPods considers the lock stale when it is older than the Podfile, which
  a fresh checkout makes unpredictable.

### What is not cached, on purpose

- `build/` (compiled `.app`, `.xcarchive`, pods build products): it is large,
  mostly changes every run, and restoring stale Xcode output causes confusing
  link errors.
- `.dart_tool/` and the generated plugin copies under it: they are cheap to
  regenerate with `dn pub get`, and a stale copy can silently shadow a
  dependency change.
- `~/.config/flutter/`: it holds the license key after `dn config`; secrets do
  not belong in caches.

### Invalidating a cache

Change the key prefix in `.github/workflows/ios.yml` (for example
`dn-pods-` → `dn-pods-v2-`), or delete the entry under **Actions → Caches**.
GitHub evicts entries that are unused for 7 days and enforces a 10 GB limit per
repository; the SDK cache is the largest entry at roughly 900 MB.

## Running the same build locally

```sh
git clone https://github.com/crazidev/native_bottomsheet.git ../dartnative_bottomsheet
dn pub get
dn config --license-key dnk_...
dn build ios --release --no-codesign
```

Then package `build/ios/iphoneos/Runner.app` as above, and share it:

```sh
npx appdrop build/ios/ipa/dngo-unsigned.ipa --label "$(git branch --show-current)"
```

## AppDrop notes

- AppDrop re-signs the app for each person, so the installed copy gets a
  per-Apple-ID bundle-id suffix. Push notifications, Sign in with Apple,
  universal links, iCloud/App Groups and in-app purchases tied to the original
  bundle id do not work in those copies.
- Apps signed with a free Apple ID expire after 7 days; a paid developer
  account gives about a year.
- Uploads are limited to 500 MB.
- Updates require the same bundle identifier and a new build number, which the
  workflow guarantees through `github.run_id`.
