# dngo_ui

The host launcher and DevTools, extracted so they can be previewed without a
native rebuild.

The widgets call `package:dngo_api` (`discover`, `refresh`,
`openProject`, `openWithLink`, `toggleTheme`, `openDevTools`, `verbose`,
`reload`, `goHome`). The shell embeds this package as its home screen and
bridges the same API, so an interpreted copy drives the real host.

## Preview without a native build

The host app must already be installed (a build that includes this API).
Then, from this directory:

```sh
dngo start
```

Open that server from the host launcher (or let auto-connect pick it up).
Edits to this package hot-reload inside the host. Theme, discovery, open,
verbose, reload, and go-home buttons call the shell — they are not fake
callbacks.

### Vercel

Connect this directory as a Vercel project named `dartnative_go-dngo_ui` on
the same GitHub repository as the example and playground apps. The compiled
bundle is committed in `preview/`. Vercel copies that folder to `dist/` and
does not run the Dart build. Refresh the bundle after changing this package:

```sh
dngo build preview --project=pkgs/dngo_ui --output=pkgs/dngo_ui/preview
```

Open the deployment URL in the DartNative Go app.

| Setting | Value |
| :--- | :--- |
| Framework Preset | Other |
| Root Directory | `pkgs/dngo_ui` |
| Install Command | `npm install --no-audit --no-fund` |
| Build Command | `node scripts/build-preview.mjs` |
| Output Directory | `dist` |

## Launch splash

`ProjectSplashScreen` is what the shell shows while a project opens.

1. Until the app name, icon, splash image, and splash color are loaded, the
   screen is only a centered progress indicator and "Fetching project metadata".
2. After that metadata arrives, the splash image is fetched into the image
   cache. The fetching screen stays up until the image is cached, for at most
   two seconds, so the branded splash does not appear empty.
3. The name, image, and splash color then stay on screen while the remaining
   assets and the AST bundle download. The status line under the branding
   tracks that work.

The package name shown on a server card comes from `dngo.config.dart`
(`dngo UI`). The card reads it from the server manifest when the host still
has the hostname.

The launcher row shows the app name and loads the project icon with
`Image.network`. The icon is fetched into the image cache before that widget
is built, and a new icon URL is fetched again instead of reusing the previous
picture.

## DevTools

`HostDevToolButton` (floating pill) and `HostDevToolSheet` (native bottom
sheet) live in `lib/src/devtool/` and are exported from
`package:dngo_ui/dngo_ui.dart`.

- `HostLauncher` renders the pill and opens the sheet only when it runs as a
  previewed guest; the shell's home route shows no pill, as before. Host
  actions (rescan, theme, mode, verbose, cache, reload, home) live there
  instead of the app-bar menu.
- A previewed copy reads `DartGoHost.isPreviewed == true`, renders its own
  pill, and calls `claimDevTools()`, so the shell hides its own overlay and
  only this editable copy is on screen.
- On teardown the guest calls `releaseDevTools()` and the shell overlay comes
  back for the next project.
- The shell's `DevToolOverlay` still serves guest projects that do not contain
  this package (their only DevTools).

Editing these files while previewing hot-reloads the DevTools UI itself.

Network and Logs open inside that sheet. Until the host records live traffic
they show built-in demo calls and log lines, so the tools can be previewed
without a native rebuild. A host rebuild is what turns the same screens onto
real requests and logs.

The network page uses the same custom header as the DevTools sheet: a glass
back button, the title, a search action that expands into the title, and one
button that expands to Clear, Date, and Size. Date is the default sort.
Filter chips sit on one horizontal row and are taller. Status and Hostname
show an icon and a chevron. Status takes the color of the chosen state
(green, red, or blue) on the chip and in its picker. That picker is its own
sheet, with the DevTools glass background, inset list, and a glass close
button. Rows use the same grouped card as the project list.
