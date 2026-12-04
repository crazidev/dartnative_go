# iOS CI (unsigned IPA + Simulator)

Two workflows:

| Workflow | Builds | Publishes | Use it when |
| :--- | :--- | :--- | :--- |
| [`ios-unsigned.yml`](../.github/workflows/ios-unsigned.yml) | the unsigned iPhone `.ipa` only | never | you want a build to upload to AppDrop yourself |
| [`ios.yml`](../.github/workflows/ios.yml) | the unsigned `.ipa` **and** the Simulator app | only when asked | you want both artifacts, or CI publishing |

## `ios-unsigned.yml` — unsigned iPhone IPA

Manual dispatch only, one artifact, no AppDrop credentials:

```sh
gh workflow run ios-unsigned.yml --ref <branch>
gh workflow run ios-unsigned.yml --ref <branch> -f build_number=1.0.4 -f label="beta"
```

It produces `dngo-unsigned-ipa-<build>` and ends with a summary telling you to
run `npx appdrop dngo-unsigned-<build>.ipa`. The build number defaults to the
run id, so each run is a build AppDrop accepts as newer than the last; pass
`build_number` to control it yourself. The only secret it needs is
`DN_LICENSE_KEY`.

This is the workflow to use for a manual "build → download → upload to AppDrop
→ install on the phone" loop. It also keeps its own concurrency group, so it
never cancels the full iOS run.

## `ios.yml` — both artifacts, optional publishing

[`.github/workflows/ios.yml`](../.github/workflows/ios.yml) builds two separate
artifacts on macOS, one per deliverable:

| Artifact | Contents | Purpose |
| :--- | :--- | :--- |
| `dngo-ipa-<build>` | `dngo-unsigned-<build>.ipa` | Unsigned device build. [AppDrop](https://docs.appdrop.app) re-signs it with each installer's Apple ID. |
| `dngo-simulator-<build>` | `Runner.app` (the bundle itself) | Simulator build (debug). Drag `Runner.app` into an iOS Simulator, or `xcrun simctl install booted Runner.app`. |

They download independently, so taking the IPA never pulls the ~96 MB Simulator
bundle with it. The Simulator artifact is the `.app` directory rather than a
`.zip`: `upload-artifact` already stores its contents as a zip, so a `ditto`
archive would only be a zip inside a zip, and the bundle keeps its layout for a
direct drag-and-drop.

The IPA is **never signed in CI**. The runner needs no certificates, no
provisioning profiles and no Apple developer account — only the DartNative
license key, which is compiled into the app.

## Triggers

- **`workflow_dispatch`** — run it by hand, on any branch. Optional `label`,
  `publish_only`, `skip_simulator` (device IPA only; skips the Simulator
  `.app`), and `artifact_build` inputs. This is how you build a pull request
  whose branch is not on the list below.
- **Push to `main`** — builds, uploads artifacts and publishes to AppDrop.
- **Push a `v*` tag** — builds, uploads artifacts and publishes.
- **Pull request** — does not build, unless the pull request's head branch
  has been added to the allowlist in
  [`.github/workflows/ios.yml`](../.github/workflows/ios.yml) (the `fromJSON`
  array in the build job's `if`). Any other pull request is skipped before a
  runner starts, so it does not use macOS minutes. The same path filter as
  before still applies to a branch that is listed.

```sh
# Build a branch that is not on the allowlist
gh workflow run ios.yml --ref <branch>

# Device IPA only (no Simulator build)
gh workflow run ios.yml --ref <branch> -f skip_simulator=true
```

To opt a branch in, add its name to that array and merge the change to the
pull request's base (or commit it on the branch itself). The next pull-request
event for that branch then builds. Until then, use the manual run above.

Every build that runs publishes; there is no `publish` input to turn it off.
The step is skipped only when `APPDROP_UPDATE_LINK` is unavailable (fork PRs
cannot read repository secrets). For a build with no publishing at all, use
`ios-unsigned.yml`.

### Re-publishing without rebuilding

Checking the AppDrop configuration (link, key, label) should not cost a
20-minute macOS build. Dispatch the workflow with **`publish_only: true`** and
it runs the `publish-only` job instead: a Linux runner downloads the newest
`dngo-ipa-*` artifact from an earlier run and publishes that, in about a minute.

```sh
gh workflow run ios.yml --ref <branch> -f publish_only=true
gh workflow run ios.yml --ref <branch> -f publish_only=true -f artifact_build=<run id>
```

`artifact_build` picks a specific build number (the run id it was built in);
without it the newest unexpired `dngo-ipa-*` artifact is used.

Before downloading anything, the job fetches the drop's public metadata (name,
bundle id, last build) and authorizes the manage key against that same link
using AppDrop's crash-report endpoint, which requires it. A key that belongs to
a different app fails in seconds instead of after an upload attempt. The drop id
itself is masked in logs because it is part of a secret, so the name and bundle
id are what identify the link.

The build number of the re-published IPA is the one it was built with, not the
current run's, so AppDrop has usually seen that version already. The job always
passes `--force`, which AppDrop requires to reuse a build number; it prints a
warning instead of failing. To publish a genuinely new build number, use the
full build workflow (or `ios-unsigned.yml`) rather than `publish_only`.

The build number is `github.run_id`, so each run produces a build AppDrop
accepts as newer than the last.

Every published build updates the **same** share link through
`APPDROP_UPDATE_LINK`. Two published builds in a row therefore overwrite each
other on that link; the most recent wins. Use `label` to tell them apart in
AppDrop's history, or give a long-lived branch its own link and secret if it
needs to stay installable independently.

## Required secrets

Add these under **Settings → Secrets and variables → Actions**.

| Secret | Required | What it is |
| :--- | :--- | :--- |
| `DN_LICENSE_KEY` | Yes (release) | Your `dnk_…` key from [dartpub.dev/framework](https://dartpub.dev/framework). Fork PRs cannot read secrets, so those builds warn and fall back to the free demo token. |
| `APPDROP_UPDATE_LINK` | Yes (publishing) | The app's link: the share link (`…/d/<id>`) or the update link (`…/d/<id>/manage#<key>`). Every published build updates that same link. |
| `APPDROP_MANAGE_KEY` | Yes, unless the link carries `#<key>` | The `<key>` from the update link. AppDrop reads this variable itself, so it works with either link form. |

### Getting the AppDrop update link

AppDrop accepts either link for `--update`, but it always needs the **manage
key** to authorize a release:

```sh
# from the CLI source (lib.mjs)
const manageKey = key || linkKey || process.env.APPDROP_MANAGE_KEY || saved?.manageKey;
```

That means a share link is fine as long as the key is supplied separately:

```sh
npx appdrop build/App.ipa --update https://appdrop.app/d/xd424iuzsd
```

works in CI only because `APPDROP_MANAGE_KEY` is set in the environment; on a
developer machine it works via the key saved when that machine created the link.

So store both:

```sh
gh secret set APPDROP_UPDATE_LINK   # https://appdrop.app/d/xd424iuzsd
gh secret set APPDROP_MANAGE_KEY    # the Xq7… key
```

Get the key from `npx appdrop links` **on the machine that created the link**;
it prints the update link, whose `#…` fragment is the key.

The workflow checks for the link and the key before calling AppDrop and fails
with a specific message if either is missing or malformed.

The workflow deliberately strips `manageUrl`/`manageKey` from the AppDrop
artifact: for a public repository, artifacts are downloadable by anyone, and
leaking the manage link would let others release builds to your link.

## How the build works

```sh
# Pin the release the repo is built with (see below)
dn use 1.8.0

# Device: unsigned release .app
dn build ios --release --no-codesign --build-number <n>

# Wrap it as Payload/Runner.app inside a .ipa
ditto -c -k --sequesterRsrc --keepParent build/ios/ipa/Payload dngo-unsigned-<n>.ipa

# Simulator: release mode is not supported, so debug
dn build ios --simulator --debug --build-number <n>
# build/ios/iphonesimulator/Runner.app is the artifact as-is
```

`dn build ipa --no-codesign` is **not** used: it creates an `.xcarchive` but
skips IPA export when codesigning is disabled. Building the device `.app` and
zipping `Payload/` ourselves produces the unsigned IPA AppDrop expects.

The repository depends on `native_bottomsheet` through
`path: ../dartnative_bottomsheet`, so the workflow clones
[`crazidev/native_bottomsheet`](https://github.com/crazidev/native_bottomsheet)
next to the checkout before `dn pub get`. Keep that in mind if you run the
build in another CI system.

The clone uses `NATIVE_BOTTOMSHEET_REF` (currently `dev`), **not** the default
branch. `main` is 0.1.0 and omits `s.static_framework = true`; because
FlexLayout ships a static binary, `pod install` then fails with "transitive
dependencies that include statically linked binaries". The workflow compares the
cloned version with the one in `pubspec.lock` and fails early with a clear
message if they drift.

## DartNative release pin

The workflow builds with **DartNative 1.8.0**, set as `DN_RELEASE` in the
workflow `env` block. The installer only ever fetches `dn-sdk/latest`, so the
release is selected explicitly after installing:

```sh
dn use 1.8.0
```

This matters because `pubspec.lock` and `dn_plugins.lock` record 1.8.0 and the
plugin versions resolved against it. Building with `latest` silently re-stamps
the app with a newer SDK — a previous run logged:

> This app was last built with DartNative 1.8.0; this SDK is 1.10.0, and the app
> now records 1.10.0.

The step then verifies `dn releases` reports the pinned release as in use and
fails with an explicit error otherwise, so a broken switch can never produce a
build from an unintended SDK.

To move the pin, change `DN_RELEASE` **and** re-resolve the lockfiles
(`dn use <release> && dn pub get`) so the committed state matches.

## Caching

The workflow restores five caches before doing any work. The first cold run is
slow; later runs skip the ~900 MB DartNative SDK/engine download, most package
downloads, and usually `pod install`.

| Cache | Paths | Key | What it saves |
| :--- | :--- | :--- | :--- |
| DartNative SDK + engine | `~/zero` | `dn-sdk-<os>-<release>-<tarball sha256>` | The installer run and the first-run engine download (~900 MB). |
| Pub packages | `~/.pub-cache` | `dn-pub-<os>-<hash of pubspec.yaml, pubspec.lock, dn_plugins.lock>` | Downloading dependency tarballs. |
| CocoaPods specs | `~/.cocoapods`, `~/Library/Caches/CocoaPods` | `dn-pods-specs-<os>-<Podfile.lock hash>` | Fetching pod metadata when `pod install` does run, and re-downloading pod archives. |
| Installed pods | `ios/Pods`, `ios/.symlinks`, `build/ios/pod_inputs.fingerprint` | `dn-pods-<os>-mirror1-<sdk sha>-<native_bottomsheet commit>-<Podfile/lock/project/pubspec hash>` | `pod install` itself (~1 min for this plugin set). |
| iOS build products | the whole `build/` tree, swept clean of `*.ipa`, `*.zip`, `ipa/` and AppDrop metadata before save | `dn-build-v2-<os>-<release>-<Xcode version>-<sdk sha>-<Podfile/lock/project/pubspec hash>` | Recompiling unchanged pods and frameworks; only changed sources rebuild. |
| onnxruntime mirror archives | `~/.cache/dn-onnx-mirror` | `dn-onnx-<sha256 of both archives>` | The ~49 MB mirror download while the outage workaround is in place. |
| npm | `~/.npm` | `dn-npm-<os>-<workflow file hash>` | Re-downloading the `appdrop` package for `npx`. |

### How the keys work

- The SDK key is the pinned release plus the sha256 of the published
  `dn-sdk.tar.gz` (resolved from the `.sha256` sidecar before the cache is
  restored). An exact hit skips the installer entirely. A partial hit (a newer
  `latest` tarball) still reinstalls the tool but the installer keeps
  `~/zero/bin/cache`, which is where the engine lives; `dn use` then returns the
  SDK to the pinned release.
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
- The build-products key adds the **Xcode version** (`xcodebuild -version`),
  because a build directory produced by a different toolchain is worse than no
  cache at all. `restore-keys` fall back to an older build for the same Xcode
  release, so a changed dependency still reuses the compiled pods.

### What is not cached, on purpose

- **The exported binaries.** The whole `build/` tree *is* cached (see above),
  but every `*.ipa`, `*.zip`, packaging `ipa/` directory and AppDrop metadata
  file is deleted by the "Trim exported binaries from the build cache" step,
  which runs after every upload. The IPA lives in the Actions artifact only,
  so the build cache never stores a distributable binary.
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

## Upstream outage: onnxruntime pods (temporary workaround)

Since **2026-11-17** iOS builds cannot download the `onnxruntime-c` and
`onnxruntime-objc` pods:

- `download.onnxruntime.ai` serves a `*.azureedge.net` certificate (so curl
  fails with error 60) and returns **404 for every path**, including the root.
- `microsoft/onnxruntime` and its releases return **404**; Microsoft says some
  repositories were made private while they investigate malicious content.
- CocoaPods trunk still publishes the pod specs (latest `1.30.0`), but every
  version points at that dead host.

The app needs these pods: `dartnative_supertonic_tts` (on-device TTS) depends on
`dartnative_onnxruntime`, whose podspec requires `onnxruntime-objc ~> 1.21`.

Until upstream recovers, the workflow:

1. downloads both archives from a community mirror
   (`BasedHardware/omi` release `mobile-build-deps-onnx-1.23.0`),
2. verifies each against a pinned **sha256** in the workflow `env` block, and
3. generates `ios/dn-ci/onnxruntime-{c,objc}.podspec.json` from the immutable
   trunk specs, rewriting only their `source` to the mirror, and patches
   `ios/Podfile` (in the runner workspace only) to use them:
   `pod 'onnxruntime-c', :podspec => File.join(__dir__, 'dn-ci', …)`.

The podspec route is required because CocoaPods rejects a version together with
an external source (`A dependency with an external source may not specify
version requirements`), and the mirror archives contain no podspec of their
own. The podspec carries the version instead, so `Podfile.lock` still records
`1.23.0`.

Notes:

- **1.23.0, not 1.30.0.** The only complete mirror of both pods is 1.23.0. It
  satisfies the plugin's `~> 1.21` constraint, so it is a supported version,
  but it is a downgrade from the `Podfile.lock` in the repo. CI's `pod install`
  updates the lock in the workspace; the committed lock is untouched.
- **The archives are re-zips, not Microsoft's original bytes.** The sha256 pins
  guarantee CI always builds the same bytes, but they do not establish
  Microsoft provenance. Treat this as a temporary measure, not a permanent
  dependency, and prefer a mirror you control if you keep it for long.
- The patch is CI-only: local `ios/Podfile` and `Podfile.lock` are unchanged, so
  developer machines still need their own workaround (or a warm CocoaPods
  cache) until upstream is fixed.

### Removing the workaround

When `https://download.onnxruntime.ai/pod-archive-onnxruntime-c-1.30.0.zip`
returns 200 with a valid certificate:

1. Delete the `DN_ONNX_*` entries from the workflow `env` block.
2. Delete the three steps `Cache onnxruntime mirror archives`,
   `Verify onnxruntime mirror archives`, and
   `Pin onnxruntime pods to the verified mirror`.
3. Bump `mirror1` in the installed-pods cache key (or leave it; it only
   affects cache reuse).

Track the upstream issue at `microsoft/onnxruntime` (repository currently
404) or `BasedHardware/omi#25949`.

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

That is exactly what `ios-unsigned.yml` does on CI — useful when you have no
macOS machine to build on.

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

### Publishing failures

`AppDrop: No key for <link>` means the link reached the runner without its
`#<key>` fragment and `APPDROP_MANAGE_KEY` is empty. AppDrop resolves the key
as `--key` → the link's `#` fragment → `$APPDROP_MANAGE_KEY` → the key saved on
the machine that created the link; only the third of those exists in CI. Set
`APPDROP_MANAGE_KEY` (see "Getting the AppDrop update link"), or store the whole
update link with its fragment.

`HTTP 403: This key can't update this link` means the key **is** present but
belongs to a **different app** than the link. `APPDROP_UPDATE_LINK` and
`APPDROP_MANAGE_KEY` must come from the same app. The simplest way to make that
impossible to get wrong is to store the self-contained update link instead:

```sh
gh secret set APPDROP_UPDATE_LINK   # https://appdrop.app/d/<id>/manage#<key>
```

The fragment carries the key, so a link/key mismatch cannot happen. Run
`npx appdrop links` **on the machine that created the link** to read it —
AppDrop keeps the key there and nowhere else.
