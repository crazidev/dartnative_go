# CI (tests, iOS, Android, releases)

Six workflows:

| Workflow | Runs | Publishes | Use it when |
| :--- | :--- | :--- | :--- |
| [`test.yml`](../.github/workflows/test.yml) | `dn analyze` + the host test suite on Linux | never | every change; it gates iOS and Android builds on `main` |
| [`ios-unsigned.yml`](../.github/workflows/ios-unsigned.yml) | the unsigned iPhone `.ipa` only | never | you want an iOS build to upload to AppDrop yourself |
| [`ios.yml`](../.github/workflows/ios.yml) | the unsigned `.ipa` **and** the Simulator app | AppDrop (when the build runs) | you want both iOS artifacts, or CI publishing |
| [`android.yml`](../.github/workflows/android.yml) | signed `.aab`, then a universal `.apk` packaged from that bundle | Google Play, when a manual run or release asks for it | you want a Play bundle, a sideload APK, or a Play track upload |
| [`release.yml`](../.github/workflows/release.yml) | unsigned IPA, signed AAB/APK, and CLI archives | AppDrop, Google Play internal testing, then one unified GitHub Release (`DartNative Go (SDK <version>)`) | you push a tag such as `v1.0` |
| [`cli.yml`](../.github/workflows/cli.yml) | `dngo` binaries for Linux, macOS, and Windows | artifacts consumed by `release.yml` | called by `release.yml`, PRs, or manual dispatch |
| [`cli-publish.yml`](../.github/workflows/cli-publish.yml) | stage & validate `dngo` package | `dartpub.dev` via `dn publish` & `dn sync` | automatically on `main` CLI changes, or manual dispatch |

App and CLI ship together in the same `v*` release. See [Releasing](#releasing).

## `test.yml` — analyzer + host tests

Runs on Linux (no macOS capacity needed), on every push to `main` and on pull
requests that touch `lib/`, `test/`, the workspace packages, or the toolchain
pins:

```sh
gh workflow run test.yml --ref <branch>
```

It installs the pinned DartNative release, runs `dn analyze`, and then
`dn test test/`. The analyzer gate is **errors only**: the tree carries
pre-existing warnings and info lints, so `dn analyze`'s non-zero exit for those
is reported as a warning instead of failing the run. Device-gated test groups
skip themselves on the host.

On `main`, both `ios.yml` and `android.yml` are triggered by this workflow's
successful completion (`workflow_run`), not by the push itself. A red test run
therefore never builds or publishes a release. A pull request builds the iOS
IPA only when its head branch is on the `ios.yml` allowlist; Android builds
run on Linux and verify pull requests touching Android or app sources directly.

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

## `ios.yml` — both artifacts, AppDrop publishing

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
- **Push to `main`** — starts `test.yml`; once it succeeds, this workflow
  builds, uploads artifacts and publishes to AppDrop.
- **Push a `v*` tag** — does not start this file directly. [`release.yml`](../.github/workflows/release.yml) calls it (device IPA only), publishes to AppDrop, and attaches the IPA to the GitHub Release.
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
dn use 1.10.1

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

The workflow builds with **DartNative 1.10.1**, set as `DN_RELEASE` in the
workflow `env` block. The installer only ever fetches `dn-sdk/latest`, so the
release is selected explicitly after installing:

```sh
dn use 1.10.1
```

This matters because `pubspec.lock` and `dn_plugins.lock` record 1.10.1 and the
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

The workflow restores several caches before doing any work. The first cold run is
slow; later runs skip the ~900 MB DartNative SDK/engine download, most package
downloads, and usually `pod install`.

| Cache | Paths | Key | What it saves |
| :--- | :--- | :--- | :--- |
| DartNative SDK + engine | `~/zero` | `dn-sdk-<os>-<release>-<tarball sha256>` | The installer run and the first-run engine download (~900 MB). |
| Pub packages | `~/.pub-cache` | `dn-pub-<os>-<hash of pubspec.yaml, pubspec.lock, dn_plugins.lock>` | Downloading dependency tarballs. |
| CocoaPods specs | `~/.cocoapods`, `~/Library/Caches/CocoaPods` | `dn-pods-specs-<os>-<Podfile.lock hash>` | Fetching pod metadata when `pod install` does run, and re-downloading pod archives. |
| Installed pods | `ios/Pods`, `ios/.symlinks`, `build/ios/pod_inputs.fingerprint` | `dn-pods-<os>-mirror1-<sdk sha>-<native_bottomsheet commit>-<Podfile/lock/project/pubspec hash>` | `pod install` itself (~1 min for this plugin set). |
| iOS build products | the whole `build/` tree, swept clean of `*.ipa`, `*.zip`, `ipa/` and AppDrop metadata before save | `dn-build-v2-<os>-<release>-<Xcode version>-<sdk sha>-<Podfile/lock/project/pubspec hash>` | Recompiling unchanged pods and frameworks; only changed sources rebuild. |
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

## onnxruntime pods (retired workaround)

`dartnative_onnxruntime` **1.6.6** depended on the `onnxruntime-c` and
`onnxruntime-objc` CocoaPods, whose upstream archives were unavailable from
2026-11-17. The workflow pinned community-mirror archives with checksum-verified
podspecs to work around that.

**1.6.7** (shipped with DartNative 1.10.1) vendors `onnxruntime.xcframework`
inside the plugin podspec and no longer declares those CocoaPods dependencies.
The mirror steps and `DN_ONNX_*` variables are gone; `pod install` resolves the
vendored framework directly. If a future plugin release reintroduces the pod
dependency, restore the mirror approach from the git history of
`.github/workflows/ios.yml`.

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

---

## `android.yml` — AAB, universal APK, and Play upload

[`.github/workflows/android.yml`](../.github/workflows/android.yml) builds a
**Google Play App Bundle** on `ubuntu-latest`, then packages a **universal
release APK** (`arm64-v8a` and `x86_64`) from that bundle with bundletool
`1.18.3`. It uses the same pinned DartNative release (`DN_RELEASE: "1.10.1"`)
and sibling `native_bottomsheet` checkout as `ios.yml`.

### Artifacts and triggers

| Trigger | What it does |
| :--- | :--- |
| **`workflow_dispatch`** | Builds the AAB and packages the universal APK on any branch. By default it also uploads the signed AAB to Play `internal`. Optional inputs: `build_number`, `build_name`, `upload_play`, `play_track` (`internal`, `alpha`, `beta`, `production`), and `reupload_run_id`. |
| **Push to `main`** | Runs after `test.yml` succeeds (`workflow_run`) and uploads the AAB, universal APK, and `.sha256` files as GitHub Actions artifacts only. |
| **Called by `release.yml`** | A `v*` tag runs [`release.yml`](../.github/workflows/release.yml), which calls this workflow. `versionName` is the tag without `v` (`v10.0` → `10.0`), the release keystore is required, the AAB is uploaded to the chosen Play track, and `release.yml` attaches `dngo-<tag>-universal.apk` and `dngo-<tag>.aab` to the GitHub Release. |
| **Pull request** | Runs on PRs touching Android, app, or dependency files to verify the AAB builds and the packaged APK contains both `arm64-v8a` and `x86_64`. |

```sh
# Build the AAB, package the universal APK, and upload to internal testing
gh workflow run android.yml --ref <branch>

# Build without uploading to Play
gh workflow run android.yml --ref <branch> -f upload_play=false

# Upload to open testing
gh workflow run android.yml --ref <branch> -f play_track=beta

# Reupload a previously built signed AAB to a track without rebuilding
gh workflow run android.yml --ref <branch> -f reupload_run_id=<run-id> -f play_track=internal

# Override Android versionCode and versionName
gh workflow run android.yml --ref <branch> -f build_number=42 -f build_name=0.2.0
```

Play track names:

| Play Console | `play_track` |
| :--- | :--- |
| Internal testing | `internal` |
| Closed testing | `alpha` |
| Open testing | `beta` |
| Production | `production` |

A reupload uses the AAB artifact from the earlier Android run. Use it to retry
a failed Play publish. Google Play accepts that same `versionCode` on another
track when the bundle is already in the app; a second upload of a version code
Play already stored is rejected.

Google Play can require the first bundle for a new app listing to be uploaded
in Play Console before the API accepts uploads. After that first Console
upload, CI and `reupload_run_id` can publish later bundles.

Play Console also needs a public privacy policy URL. Use
[`docs/privacy-policy.md`](privacy-policy.md):

`https://github.com/crazidev/dartnative_go/blob/main/docs/privacy-policy.md`

> **Why `github.run_number` instead of `github.run_id`?** Android `versionCode`
> must be a 32-bit signed integer (`1`–`2100000000` on Google Play).
> `github.run_id` exceeds `Int32.MAX_VALUE`, so `android.yml` defaults to
> `github.run_number`, which stays small and increments monotonically per run.

### Android release signing setup in GitHub

[`android/app/build.gradle.kts`](../android/app/build.gradle.kts) reads release
signing credentials from `android/key.properties` when that file exists and
falls back to the debug keystore when it is absent (so local `dn run --release`
and fork PRs continue to work). Both `android/key.properties` and
`*.jks`/`*.keystore` are git-ignored.

To enable release signing in GitHub Actions, add four repository secrets under
**Settings → Secrets and variables → Actions**:

| Secret | What it is |
| :--- | :--- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded release keystore (`.jks` or `.keystore`), single-line (no line wraps needed; whitespace is stripped during decode). |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password (`storePassword`). |
| `ANDROID_KEY_ALIAS` | Alias of the signing key inside the keystore (`keyAlias`). |
| `ANDROID_KEY_PASSWORD` | Password for that key alias (`keyPassword`). |
| `PLAY_SERVICE_ACCOUNT_JSON` | Full Google Play service account JSON. Required when a run uploads or reuploads an AAB. |

If **all four** secrets are set, the workflow decodes the keystore into
`$RUNNER_TEMP` (outside the repository), validates the alias and store password
with `keytool -list` before Gradle starts, writes a `0600`
`android/key.properties` for the build, verifies the final APK signature with
`apksigner verify --print-certs`, and deletes both files in an `always()`
cleanup step before caches are saved.

If **none** of the four secrets are set, the workflow logs a warning, builds
with the debug keystore, and names the outputs `*-debug-signed.aab` and
`*-debug-signed.apk` so they cannot be mistaken for a release-signed build.
Play upload refuses a debug-signed AAB. A `v*` release fails until all four
secrets are set. If only **some** (1–3) of the secrets are set, the workflow
fails immediately so a misconfiguration never produces a silently debug-signed
artifact.

Store the Play service account JSON as `PLAY_SERVICE_ACCOUNT_JSON`. The
service account must already have permission for `com.beatcodestudio.dngo` in
Play Console. Manual Android runs upload by default, so that secret is
required unless `upload_play=false`.

```sh
gh secret set PLAY_SERVICE_ACCOUNT_JSON < play-service-account.json
```

#### 1. Generate a release keystore (one-time)

If you do not already have a release keystore for `com.beatcodestudio.dngo`:

```sh
keytool -genkeypair -v \
  -keystore dngo-release.jks \
  -storetype PKCS12 \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000 \
  -alias dngo-release
```

> **Back up `dngo-release.jks` and its passwords securely (e.g. a password
> manager).** Android rejects in-place upgrades signed with a different key, and
> Google Play permanently ties the app to its upload/signing key. Never commit
> the keystore to git.

#### 2. Upload the secrets to GitHub

```sh
# Base64-encode without line wraps:
# macOS:
base64 -i dngo-release.jks | tr -d '\n' | gh secret set ANDROID_KEYSTORE_BASE64
# Linux:
base64 -w 0 dngo-release.jks | gh secret set ANDROID_KEYSTORE_BASE64

# Set the remaining secrets (prompts securely without echoing to shell history):
gh secret set ANDROID_KEYSTORE_PASSWORD
gh secret set ANDROID_KEY_ALIAS
gh secret set ANDROID_KEY_PASSWORD
```

#### 3. Local release signing (optional)

To sign release builds locally with the same keystore, create
`android/key.properties` (git-ignored):

```properties
storeFile=/absolute/path/to/dngo-release.jks
storePassword=your-keystore-password
keyAlias=dngo-release
keyPassword=your-key-password
```

Then run:

```sh
dn build appbundle --release --no-tree-shake-icons
# Output: build/app/outputs/bundle/release/app-release.aab
```

### Android CI caching

| Cache | Paths | Key |
| :--- | :--- | :--- |
| DartNative SDK + Android engine | `~/zero` | `dn-sdk-android-<os>-<release>-<tarball sha256>` (falls back to `test.yml`'s `dn-sdk-` cache) |
| Pub packages | `~/.pub-cache` | `dn-pub-<os>-<hash of pubspec.yaml, pubspec.lock, dn_plugins.lock>` |
| Gradle wrapper & deps | `~/.gradle/caches`, `~/.gradle/wrapper` | `dn-gradle-<os>-<native_bottomsheet sha>-<Gradle & lockfile hashes>` |

Signing files (`android/key.properties`, `$RUNNER_TEMP/upload-keystore.jks`)
and Gradle cache lockfiles are removed in the `always()` cleanup step before
caches are saved.

## Releasing

App and CLI ship together in **one** unified GitHub Release marked **Latest**,
triggered by pushing a `v*` tag (for example `v1.0` or `v1.0.1`):

```sh
# Tag a commit that already contains release.yml and cli.yml.
git tag v1.0
git push origin v1.0
```

### Unified release (`release.yml`)

[`.github/workflows/release.yml`](../.github/workflows/release.yml) calls
`ios.yml` (device IPA only, no Simulator), `android.yml`, and `cli.yml` in
parallel, then opens one GitHub Release titled `DartNative Go (SDK <version>)`.

1. **Unsigned IPA.** `dn build ios --release --no-codesign`. The marketing
   version (`--build-name`) is the tag without `v`: `v1.0` stamps `1.0`.
   AppDrop reads that from the IPA, so the share link shows SDK `1.0`.
2. **AppDrop.** The IPA is uploaded to `APPDROP_UPDATE_LINK` with the label
   `SDK 1.0`. The workflow checks that AppDrop's `shortVersion` equals `1.0`,
   and fails if it does not.
3. **Signed AAB and APK.** The workflow builds a release AAB, packages a
   universal `arm64-v8a` + `x86_64` APK from that bundle, and uploads the AAB
   to Play `internal` unless `skip_play_upload` is set. `versionName` is the
   same tag version (`1.0`). The four `ANDROID_KEYSTORE_*` secrets are
   required. A missing keystore fails the release instead of falling back to
   the debug key. Play upload also needs `PLAY_SERVICE_ACCOUNT_JSON`.
4. **CLI binaries (`cli.yml`).** Compiles `dngo` with `dart tool/build_cli.dart`
   (Dart SDK only, no license key) for `linux-x64`, `linux-arm64`,
   `macos-arm64`, `macos-x64`, `windows-x64`, and `windows-arm64`.
5. **GitHub Release.** Notes include the release summary, App install/update
   table (iOS AppDrop + unsigned IPA, Android APK), CLI install/update steps
   (macOS/Linux `install.sh`, Windows `install.ps1`, and `dngo use`), a link to
   [`SUPPORTED_PLUGINS.md`](../SUPPORTED_PLUGINS.md), and the matching section
   of [`CHANGELOG.md`](../CHANGELOG.md) (`## [1.0]` or `## [1.0.0]`; if neither
   exists, `[Unreleased]`).

   Assets attached:

   | Asset | What it is |
   | :--- | :--- |
   | `dngo-v1.0-unsigned.ipa` | Unsigned iPhone build. `dngo install:ios` picks any `.ipa` on the latest release. |
   | `dngo-v1.0-universal.apk` | Release-signed universal APK packaged from the AAB. |
   | `dngo-v1.0.aab` | Release-signed Play App Bundle. |
   | `dngo-*.tar.gz`, `dngo-*.zip` | Standalone CLI archives for Linux, macOS, and Windows (fetched automatically by `install.sh`, `install.ps1`, and `dngo use`). |
   | `*.sha256`, `SHA256SUMS.txt` | Checksums for all app and CLI assets. |
   | `install.sh` | POSIX installer for macOS and Linux. |
   | `install.ps1` | PowerShell installer for Windows. |
   | `CHANGELOG.md` | The changelog at the tagged commit. |
   | `SUPPORTED_PLUGINS.md` | DartNative and community plugins in this shell: version and Android / iOS. |

### Installing and switching CLI versions

```sh
# macOS / Linux
curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh

# Pin a specific version on macOS / Linux
curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | DNGO_VERSION=v1.0 sh
```

```powershell
# Windows (PowerShell)
irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex

# Pin a specific version on Windows
$env:DNGO_VERSION='v1.0'; irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
```

Both installers cache each version under `~/.dngo/versions/<tag>/` and track
the active version in `~/.dngo/current`. Switch versions (reusing cached
binaries without re-downloading):

```sh
dngo use 1.0
dngo use --list
dngo use 1.0 --force   # re-download even if cached
```

Before tagging, move the notes you want into a version heading:

```markdown
## [1.0.0] - 2026-12-15
```

`v1.0` and `v1.0.0` both match that heading. `v1.0` also matches `## [1.0]`.

### Secrets a release needs

The same secrets as the iOS and Android workflows.

| Secret | Used for |
| :--- | :--- |
| `DN_LICENSE_KEY` | Compiled into the IPA and the Android build. |
| `APPDROP_UPDATE_LINK` | Required on a `v*` release. Share link or `…/manage#<key>`. |
| `APPDROP_MANAGE_KEY` | Required when the update link has no `#<key>` fragment. |
| `ANDROID_KEYSTORE_BASE64` | Release keystore. Required on a `v*` release. |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password. |
| `ANDROID_KEY_ALIAS` | Key alias. |
| `ANDROID_KEY_PASSWORD` | Key password. |
| `PLAY_SERVICE_ACCOUNT_JSON` | Play service account JSON. Required when the release uploads the AAB. |


## Firebase push notifications

Add these repository secrets (paste the raw file contents, or base64 of it):

- `GOOGLE_SERVICES_JSON`: Android app `com.beatcodestudio.dngo`
- `GOOGLE_SERVICE_INFO_PLIST`: iOS app `com.beatcodestudio.dartnativego` (also upload the APNs key in Firebase)

### Device registration and sending pushes (`firestore_kit` + `functions/`)

The host app talks to Cloud Firestore through the pure-Dart
[`firestore_kit`](https://dartpub.dev/plugins/firestore_kit) package
(`FirebaseFirestore.instance` discovers the project from the shipped
`GoogleService-Info.plist` / `google-services.json`). Flow, implemented in
`pkgs/dngo_ui/lib/src/launcher/push_device_registration.dart` and surfaced
in Settings → **Push notifications**:

1. The user grants notification permission (Settings page → *Request
   permission*). Only then can FCM return a registration token (on iOS the
   token requires the grant; on Android it does not).
2. The app generates a random **Go push token** (`dgo_` + 43 base64url
   chars, 256-bit) once, persists it on device, and uploads one document
   to `push_devices/<goPushToken>` (the doc id *is* the token):

   | Field | Meaning |
   | :--- | :--- |
   | `fcmToken` | FCM registration token |
   | `goPushToken` | Same token as the doc id, for rules/queries |
   | `platform`, `operatingSystem`, `osVersion`, `locale`, `hostname` | Device details |
   | `appVersion` | Host app version |
   | `permissionGranted` | Whether push permission was granted |
   | `createdAt`, `updatedAt`, `lastSeenAt` | Server timestamps (`createdAt` only on first registration) |

3. Sending uses the Go token as the address (and credential). The
   settings page's *Send test push* form — paste a Go token, title, body —
   writes a `push_commands` document (`status: "pending"`).

Server side ([`functions/`](../functions/src/index.ts), deploy with
`firebase deploy --only functions,firestore:rules`):

- `onPushCommandCreated` watches `push_commands`, resolves the Go token
  to the device's FCM token, sends via FCM, and stamps the command
  `sent`/`failed`. This is the write path for the in-app send page.
- `sendPushApi` is the same send over HTTP for external callers:

  ```sh
  curl -X POST https://<region>-<project>.cloudfunctions.net/sendPushApi \
    -H 'Content-Type: application/json' \
    -d '{"goPushToken":"dgo_…","title":"Hi","body":"It works"}'
  # 200 {"ok":true,"messageId":"…"} · 400 validation · 404 unknown token
  ```

  Possessing the Go push token authorizes pushes to that one device (by
  design — it is the paste-in credential), so treat it like an API key.

[`firestore.rules`](../firestore.rules) matches this model: a client may
create/update only its own `push_devices` doc (doc id == `goPushToken`,
allowlisted fields) and create `pending` `push_commands`; reads of device
docs (which contain FCM tokens) are server-only via the Admin SDK.
Deploying needs a Blaze-plan Firebase project (Cloud Functions + FCM
sending); the app degrades gracefully without it — registration writes
queue offline and commands stay `pending`. Offline behavior on the
device: the FCM token is persisted locally at registration, Firestore's
write queue is disk-backed (`enablePersistence` in `lib/main.dart`, so
queued writes survive process death and replay on reconnect), the
registration reports `synced: false` until the server acknowledges, and
the app self-heals immediately on open (`_healPushRegistration` in
`lib/main.dart`: live `getToken()`, falling back to the persisted
token, plus re-registration on FCM token refresh) — so a token can
never be silently orphaned by a dead network, only delayed. Until the
write lands, senders cannot resolve that Go token yet.

Self-healing also covers permission granted by a *previewed guest app*:
guest and host run in the same process against the same Firebase
default app and APNs registration, and the guest bridges expose the
same `FirebaseMessaging.requestPermission()`/`getToken()`. A grant made
by guest code therefore syncs on the next host launch (live token) or
immediately if the host push page is opened in the same session.
(The desktop `dngo start` UI preview has no Firebase config and does
not register devices — device builds are unaffected.)

### Re-signing an existing IPA (`ios-resign.yml`)

[.github/workflows/ios-resign.yml](../.github/workflows/ios-resign.yml) takes
an IPA that `ios.yml` already built (or a Release asset), re-signs it with an
App Store distribution identity and uploads it to App Store Connect with
`altool` — no rebuild. Compared to the Codemagic workflows in
[codemagic.yaml](../codemagic.yaml), which build from source, this path costs
a few minutes on `macos-latest` instead of a full build. Codemagic has both
shapes too: `ios-appstore` builds, signs and uploads, while `ios-adhoc`
signs with Ad Hoc profiles and only keeps the IPA as a build artifact
(register device UDIDs in the Developer portal first; setup notes are in
the file).

Usage: Actions → **iOS re-sign & upload** → Run workflow.

| Input | Meaning |
| :--- | :--- |
| `source` | `artifact` (default) or `release`. |
| `run_id` | For `artifact`: paste the previous iOS run's Actions URL, its run id, or its run number — all three are accepted and resolved to the run id. The run's `dngo-ipa-*` artifact is downloaded. |
| `artifact_name` | Optional exact artifact name; empty picks the run's `dngo-ipa-*` artifact. |
| `tag`, `ipa_glob` | For `release`: the Release tag (empty = latest) and asset pattern (default `*.ipa`). |
| `build_number` | Overrides `CFBundleVersion`. Set it when that build number was already uploaded, since App Store Connect rejects duplicates. |
| `mode` | `app_store` (default): sign with the App Store profiles and upload to App Store Connect. `ad_hoc`: sign with the Ad Hoc profiles, attach the IPA to the run as an artifact, upload nothing to Apple. |
| `submit_to_testflight` | App Store mode only (default on): after `altool` uploads, wait for Apple to finish processing and assign the build to the internal TestFlight group via the ASC API. |
| `submit_beta_review` | Also submit the build for external TestFlight beta review (default off). |

Before signing it rewrites the bundle ids (app and widgets extension) to the
ones in the provisioning profiles, and patches
`UISupportedInterfaceOrientations~ipad` to all four orientations — App Store
Connect requires them for iPad multitasking (ITMS-90474), and IPAs built
before that fix omit upside-down on iPad. It then signs nested code first
(extensions, frameworks, app last) with the entitlements from each profile,
verifies the signature and keeps the signed IPA as a workflow artifact
(`dngo-signed-<mode>-<run id>`). In `app_store` mode it uploads with
`altool`; upload processing is async on Apple's side, so the TestFlight step
polls the ASC API for the processed build (matching marketing version and
build number, up to ~10 minutes) and assigns it to the first internal beta
group. In `ad_hoc` mode nothing is uploaded: download the artifact and
install the IPA on a device registered in the Ad Hoc profiles.

Secrets (`.p12`/`.mobileprovision`/`.p8` as base64, or raw where a text
format applies; see the Firebase rows above for the accepted forms). The
ASC rows are required only in `app_store` mode, the Ad Hoc rows only in
`ad_hoc` mode; the workflow fails fast naming whichever are missing:

| Secret | Used for |
| :--- | :--- |
| `IOS_DISTRIBUTION_CERT_P12` | `Apple Distribution` certificate exported as `.p12` (base64). |
| `IOS_DISTRIBUTION_CERT_PASSWORD` | Password of that `.p12`. |
| `IOS_APPSTORE_PROFILE_APP` | App Store provisioning profile for `com.beatcodestudio.dartnativego` (base64). |
| `IOS_APPSTORE_PROFILE_WIDGETS` | App Store provisioning profile for `com.beatcodestudio.dartnativego.Widgets` (base64). |
| `IOS_ADHOC_PROFILE_APP` | Ad Hoc provisioning profile for `com.beatcodestudio.dartnativego` (base64). Only for `mode=ad_hoc`. |
| `IOS_ADHOC_PROFILE_WIDGETS` | Ad Hoc provisioning profile for `com.beatcodestudio.dartnativego.Widgets` (base64). Only for `mode=ad_hoc`. |
| `ASC_API_KEY_ID` | App Store Connect API key id. Only for `mode=app_store`. |
| `ASC_API_ISSUER_ID` | App Store Connect API issuer id. Only for `mode=app_store`. |
| `ASC_API_KEY_P8` | The API key's `.p8` private key (base64 or raw PEM). Only for `mode=app_store`. |
