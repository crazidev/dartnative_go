# CI/CD, Secret Broker & Control Dashboard

All CI/CD logic across **Local**, **GitHub Actions**, **CodeMagic**, and **Expo EAS** runs through one script ([`tool/ci.sh`](../tool/ci.sh)) backed by one manifest ([`tool/ci_env.manifest.json`](../tool/ci_env.manifest.json)) and an optional Next.js + shadcn/ui Control Dashboard ([`tool/ci-dashboard/`](../tool/ci-dashboard/)).

## Workflows (Fault-Isolated Chains)

Builds only produce artifacts; store uploads run in separate chained workflows/jobs so a store failure never breaks a build or forces a rebuild.

| Workflow | Purpose | Trigger |
| :--- | :--- | :--- |
| [`test.yml`](../.github/workflows/test.yml) | `dn analyze` (errors gate) + Linux host tests | `push: [main]` / `pull_request` (code paths), manual |
| [`dart-conformance.yml`](../.github/workflows/dart-conformance.yml) | Upstream Dart SDK conformance suite | `push: [main]` / `pull_request` (`tom_d4rt_ast`), manual |
| [`ios-build-unsigned.yml`](../.github/workflows/ios-build-unsigned.yml) | Unsigned iOS `.ipa` (+ optional Simulator `.app`); optional chain to AppDrop or Re-sign | Manual, `release.yml` |
| [`ios-publish-appdrop.yml`](../.github/workflows/ios-publish-appdrop.yml) | Downloads unsigned IPA artifact by `run_id` and publishes to AppDrop | Chained, manual, `release.yml` |
| [`ios-resign.yml`](../.github/workflows/ios-resign.yml) | Job 1: download & re-sign IPA (`ad_hoc`, `app_store`, `development`) → artifact; Job 2: ASC/TestFlight upload | Chained, manual |
| [`android-build.yml`](../.github/workflows/android-build.yml) | Signed (or debug) `.aab` + universal 64-bit `.apk`; optional chain to Play | Manual, `release.yml` |
| [`android-publish-play.yml`](../.github/workflows/android-publish-play.yml) | Downloads signed `.aab` by `run_id` and uploads to Play track | Chained, manual, `release.yml` |
| [`cli.yml`](../.github/workflows/cli.yml) | Cross-platform `dngo` binaries + `dartpub.dev` publish (`409` → `dn plugin sync`) | Manual, `release.yml` |
| [`code-push.yml`](../.github/workflows/code-push.yml) | OTA `dn patch` (`ios`, `android`, `both`) | Manual |
| [`release.yml`](../.github/workflows/release.yml) | Parallel iOS + Android + CLI builds → GitHub Release → isolated AppDrop, Play, and `dartpub.dev` jobs | `v*` tags, manual |

CodeMagic ([`codemagic.yaml`](../codemagic.yaml)) and Expo EAS ([`.eas/workflows/`](../.eas/workflows/)) call the exact same `./tool/ci.sh` commands.

## Testing Locally (`tool/ci.sh`)

```sh
cp .env.ci.example .env.ci   # git-ignored
./tool/ci.sh doctor
./tool/ci.sh build-ios --dry-run
./tool/ci.sh build-android --dry-run
./tool/ci.sh audit-env
./tool/ci.sh sync-env --to github,codemagic,eas --dry-run
```

`DN_RELEASE` is read automatically from [`dn_plugins.lock`](../dn_plugins.lock).

## Runtime HTTPS Secret Pull (`CI_VAULT_TOKEN`)

Instead of duplicating every secret across platforms, jobs call `./tool/ci.sh pull-env --scope <scope>` against the dashboard's `POST /api/v1/secrets/pull` endpoint using `CI_VAULT_URL` and a scoped `CI_VAULT_TOKEN`:
- **Least privilege**: each job receives only its scope's keys (`test`, `ios-build`, `ios-appdrop`, `ios-sign-adhoc`, `ios-sign-appstore`, `ios-asc`, `android-build`, `android-play`, `codepush`, `cli-publish`).
- **Zero-leak hardening**: masks every value with `::add-mask::`, enforces `set +x`, writes binary certs/keystores only to `0700` temp dirs outside the repo, and wipes all temp files + keychains in an `EXIT` trap before caches or artifacts are saved.

## CI/CD & Credentials Dashboard (`tool/ci-dashboard/`)

```sh
cd tool/ci-dashboard
npm install
npm run dev   # http://localhost:3333
```

Features:
1. **Credentials**: Upload & validate Apple Distribution/Development `.p12`s (OpenSSL), Apple Push `.p8`s, App Store Connect `.p8`s (live ES256 JWT check), Apple Teams, Android `.jks` keystores (`keytool` + SHA-1/SHA-256), Google Play Service Account JSON (live Play tracks dry-run), and Firebase iOS/Android configs.
2. **App Bundles**: 8-step bundle wizard (`Upload new` / `Choose saved`) binding each bundle (`com.beatcodestudio.dartnativego`, `.Widgets`, `com.beatcodestudio.dngo`) to its own cert, provisioning profile, push key, ASC key, and Firebase config.
3. **Env & Sync**: Connect GitHub PAT, CodeMagic API token, and Expo token; issue/revoke scoped `CI_VAULT_TOKEN`s; check drift and sync across all 3 platforms in one click.
4. **Workflows & IPAs/OTA**: Trigger workflows on any platform, run 1-click downstream chains, inspect `.ipa` metadata/UDIDs, and generate `itms-services://` QR codes for Ad Hoc iPhone installs.
