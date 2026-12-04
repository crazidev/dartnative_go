# example

A **dartnative** app, scaffolded by `dn create`. It ships with correct iOS +
Android runner glue (so it renders instead of white-screening) and is ready for a
branded splash + app icon.

## Run it

```sh
dn pub get
dn run -d <device-id>
```

## Preview logs (Vercel / static)

Static previews cannot stream device logs over WebSocket. The host POSTs them
to `/api/logs` instead. Open the viewer (default PIN `2468`, override with
`DNGO_LOGS_PIN`):

```text
https://<your-preview>.vercel.app/logs?pin=2468
```

Agents can poll the same store:

```sh
curl -sS 'https://<your-preview>.vercel.app/api/logs?pin=2468'
```

Locally: `npm run serve` in this directory (after `npm run build`), then visit
`http://localhost:4173/logs?pin=2468`.

dartnative apps require a license. Subscribe at
[dartpub.dev/framework](https://dartpub.dev/framework), copy your license key
(`dnk_...`) from the Framework panel, and configure it once:

```sh
dn config --license-key dnk_...
```

After that `dn run` just works, on every platform. (Prefer not to store the
key? Pass it per run instead: `dn run --dart-define=DN_LICENSE_KEY=dnk_...`.)

Always use **`dn`** for run/build/pub commands — not the underlying SDK CLI.

## Make it yours

- **Your UI** — edit `lib/main.dart`.
- **App icon + launch logo** — replace `assets/dn-logo.png` with your logo, then
  regenerate icon **and** splash in one step:
  ```sh
  dart run tool/generate_app_assets.dart --source=assets/dn-logo.png --bg=#000000
  ```
  (Splash only: `dart run dartnative_splash:setup`.)
- **Plugins** — browse **[dartpub.dev](https://dartpub.dev)**. Add a package to
  `pubspec.yaml`, run `dn pub get`, and import it — pure-Dart packages and
  dartnative plugins both work as-is.

## Don't touch (unless you know the runtime)

These files are the dartnative runner glue — they're why the app renders:
`ios/Runner/{AppDelegate,SceneDelegate}.swift` + the scene block in `Info.plist`,
and `android/.../{Application,MainActivity}.kt` + the Material3 themes in
`android/app/src/main/res/values*/styles.xml`.

> Dependency paths in `pubspec.yaml` assume this app sits beside
> `dartnative_framework`. Fix them if you created it elsewhere.
