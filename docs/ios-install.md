# Installing DartNative Go on an iPhone (`dngo install:ios`)

`dngo install:ios` downloads the DartNative Go `.ipa`, re-signs it so it runs
on **your** iPhone, and installs it — no Xcode project or TestFlight needed.
Re-signing uses [`ipa-resign`](https://www.npmjs.com/package/ipa-resign), the
engine behind Expo Orbit's free-Apple-ID re-signing
([expo/orbit#372](https://github.com/expo/orbit/pull/372)).

```bash
# Interactive: asks for your iCloud email, password and 2FA code the first
# time (or when the session expired), then lets you pick a device
dngo install:ios

dngo install:ios login      # sign in / switch account
dngo install:ios logout     # forget the saved session
dngo install:ios devices    # list USB and Wi-Fi devices

# Pick a device by name or UDID, or restrict to Wi-Fi / USB
dngo install:ios --device "Ada's iPhone"
dngo install:ios --network

# A specific IPA (path or URL) and device
dngo install:ios ./DartNativeGo.ipa --apple-id you@icloud.com --udid 00008110-...

# Paid developer account with a keychain identity + profile (macOS)
dngo install:ios --identity "Apple Development: You (TEAMID)" \
                 --profile ~/Downloads/dngo.mobileprovision
```

## Flow

1. **Sign in** — if no session is saved (or it expired), you are prompted for
   your iCloud email, password (hidden) and the 6-digit 2FA code. The session
   is saved and reused; if Apple rejects it mid-run you are prompted again.
2. **Device** — USB *and* network devices are discovered with `xcrun devicectl`
   (Xcode 15+) or libimobiledevice (`idevice_id -l` / `-n`). With several
   devices you choose from a numbered list (or pass `--device`/`--udid`).
   Network devices work like Xcode's "Connect via network": pair once over
   USB, enable Wi-Fi connection, and keep the phone on the same network.
3. **IPA** — defaults to the `.ipa` asset of the latest GitHub release of
   `crazidev/dartnative_go` (override with `--ipa` or `DNGO_IPA_URL`).
4. **Sign** — with `--apple-id`, a Node helper is installed once into
   `~/.dngo/ios-install/resign-helper` and signs in to Apple (password prompt
   or `DNGO_APPLE_PASSWORD`, then the 2FA code). It mints a development
   certificate, registers the device, creates an App ID, downloads a profile
   and re-signs with zsign. The session is saved, so later runs skip login.
5. **Install** — over USB or Wi-Fi — `xcrun devicectl device install app` or `ideviceinstaller -i`.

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
