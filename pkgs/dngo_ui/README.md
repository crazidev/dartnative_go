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

## Launch splash

`ProjectSplashScreen` is what the shell shows while a project opens.

1. Until the app name, icon, splash image, and splash color are loaded, the
   screen is only a centered progress indicator and "Fetching project metadata".
2. Those details then stay on screen while the remaining assets and the AST
   bundle download. The status line under the branding tracks that work.

The dev server and `dngo build preview` put the icon and splash in
`manifest.json` as base64 (`iconBase64`, `splashBase64`) with a content hash.
The launcher row paints that icon and the app name immediately. The bytes are
cached on the device and replaced only when the hash changes.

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
