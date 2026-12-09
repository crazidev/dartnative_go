# Installing DartNative Go on an iPhone (`dngo install:ios`)

`dngo install:ios` downloads the DartNative Go `.ipa`, re-signs it so it runs
on **your** iPhone, and installs it — no Xcode project or TestFlight needed.
Re-signing uses [`ipa-resign`](https://www.npmjs.com/package/ipa-resign), the
engine behind Expo Orbit's free-Apple-ID re-signing
([expo/orbit#372](https://github.com/expo/orbit/pull/372)).

```bash
# Free (or paid) Apple ID — works on macOS, Linux and Windows
dngo install:ios --apple-id you@icloud.com

# A specific IPA (path or URL) and device
dngo install:ios ./DartNativeGo.ipa --apple-id you@icloud.com --udid 00008110-...

# Paid developer account with a keychain identity + profile (macOS)
dngo install:ios --identity "Apple Development: You (TEAMID)" \
                 --profile ~/Downloads/dngo.mobileprovision
```

## Flow

1. **Device** — the connected iPhone is found with `xcrun devicectl` (Xcode 15+)
   or libimobiledevice (`idevice_id`/`ideviceinfo`).
2. **IPA** — defaults to the `.ipa` asset of the latest GitHub release of
   `crazidev/dartnative_go` (override with `--ipa` or `DNGO_IPA_URL`).
3. **Sign** — with `--apple-id`, a Node helper is installed once into
   `~/.dngo/ios-install/resign-helper` and signs in to Apple (password prompt
   or `DNGO_APPLE_PASSWORD`, then the 2FA code). It mints a development
   certificate, registers the device, creates an App ID, downloads a profile
   and re-signs with zsign. The session is saved, so later runs skip login.
4. **Install** — `xcrun devicectl device install app` or `ideviceinstaller -i`.

## Free-account limits

* Signatures/profiles expire after **7 days** — re-run the command to renew.
* At most 10 App IDs per 7 days and 3 sideloaded apps at once.
* App extensions can't be signed — use `--strip-extensions`.
* Entitlements like push or iCloud are removed (reported after signing).
* On the phone: enable **Developer Mode** and trust the certificate in
  *Settings › General › VPN & Device Management*.

## Requirements

* Node.js 18+ and npm (for `--apple-id`).
* Xcode 15+ on macOS, or `libimobiledevice` + `ideviceinstaller` elsewhere.

`dngo install:ios --sign-out --apple-id you@icloud.com` forgets the saved session.
