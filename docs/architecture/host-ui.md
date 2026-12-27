# Host UI

The shell app around the interpreted guest.

## Files

| Path | Role |
| :--- | :--- |
| `lib/main.dart` | Product entrypoint: plugins + theme bootstrap, then the shared shell with an AST-only guest runner. Links no analyzer/source runtime, so profile/release compiles stay small. |
| `lib/main_source.dart` | Development entrypoint that also links the Source engine (`tom_d4rt`) and analyzer; use `dn run -t lib/main_source.dart` when testing Source mode. |
| `lib/host_api.dart` | Re-export of the host API (`package:dngo_api`). Interpreted guests can import `package:dngo/host_api.dart`; the shell bridges it. |
| `lib/go_logo.dart` | Re-export of `GoLogo` and `GoLogoVariant` (`package:dngo_ui`) for rendering the bundled brand mark (`brand`, `monochrome`, `tinted`) or fetching `GoLogo.path(...)`. |
| `lib/src/app_shell.dart` | Shared host shell: binds `DartGoHost`, embeds `HostLauncher` as the home route; opening a project pushes the preview route; mount/reload/restart orchestration, telemetry hooks, probe handler. Takes a `GuestRunnerBuilder`. |
| `pkgs/dngo_api` | Host API: `discover`, `refresh`, `openProject`, `openWithLink`, `toggleTheme`, `openDevTools`, `verbose`, `reload`, `goHome`, and push notification registration/send bridge. No framework UI. |
| `pkgs/dngo_ui` | Launcher UI, Settings, Push Notifications, and shared brand widgets (`GoLogo`). Calls the API. `dngo start` in this package previews it inside the host. |
| `lib/src/runner/guest_runner.dart` | Host-facing runtime interface + builder typedef implemented by `AstGuestRunner` and `InterpreterRunner`. |
| `lib/src/preview/` | `PreviewScreen` + `PreviewState`: the pushed launch/preview route (splash → mounted guest). Error surfaces are drawn by the shell layer, not here. |
| `pkgs/dngo_ui/lib/src/launcher/` | Launcher route, recent projects, server URL entry, discovery, unified Settings (`settings_tab.dart`, `host_select_field.dart`), and Push Notifications (`push_notification_page.dart`). Calls `DartGoHost`. |
| `pkgs/dngo_ui/lib/src/widgets/` | Shared host UI widgets including `GoLogo` (`go_logo.dart`). |
| `pkgs/dngo_ui/lib/src/devtool/` | Editable DevTools pill (`HostDevToolButton`) and sheet (`HostDevToolSheet`). The shell embeds these; a previewed UI renders its own copy. Agentic controls in the sheet are hidden unless `DNGO_AGENTIC_CONTROL` is set. |
| `lib/src/client/` | Persistence (`ProjectStorage`, `ThemeStorage`, `ErrorDisplayStorage`, `RuntimeModeStorage`), HTTP client, LAN scanner. |
| `lib/src/devtool/` | Shell DevTools overlay (`DevToolOverlay`): shake detector, host-owned sheet, AST profile panel. Pill/sheet widgets come from `pkgs/dngo_ui`. |
| `lib/src/widgets/` | `GuestErrorBanner`, `InterpreterErrorView`, splash, breakpoint overlay. |
| `lib/src/theme/` | shadcn tokens -> `ThemeData`; `themePreferenceProvider`. |

## Routes

- `/` — the launcher (`App.home`). Permanent root; it does not swap its
  child when a project opens.
- `/preview` — pushed by `Navigator.push` when a project is opened. Shows the
  splash while the bundle downloads, then the mounted guest. `Go Home`
  (DevTools / error view) pops back to the launcher.

## Rules

- The preview is its own native screen, so it is **not** rebuilt with the host
  root. The host publishes `PreviewState` through a `ValueNotifier`; the route
  and the DevTools overlay listen to it. Do not re-decide the `App.home` child
  while a route is pushed.
- The floating DevTools surface is the host `App`'s `builder` (see
  `_buildDevToolsOverlay` in `lib/src/app_shell.dart`), a full-screen layer the
  framework lays above every route. It stays reachable while a guest pushes its
  own screens, and as an ordinary widget layer its button receives taps. Do not
  put it inside a route (a route's widgets vanish when the guest pushes the next
  screen).
- **Guest error surfaces live in that same builder layer**, not in the preview
  route — guest-pushed screens sit *above* `/preview`, so a banner/error view
  inside the route would be hidden. Automatic surface is `GuestErrorBanner`;
  `InterpreterErrorView` opens on banner tap (`expanded`), `failedToStart`, or
  persisted full-screen mode. Inserted in `DevToolOverlay` below the floating
  button.
- DevTools button/shake are enabled **only when `PreviewState.isAppMounted`**.
  The overlay stays mounted (Navigator must not reparent); the pill is hidden
  while the full-screen error view is up.
- **The floating pill is per project.** `DevtoolVisibilityStorage` keeps a set
  of hidden project URLs, and `DevToolOverlay.showFloatingButton` (plus the
  launcher's own `_devtoolVisible`) hides only that project's pill. Shake and
  `DevToolsHost.open()` still reach the sheet, whose **FLOATING DEVTOOL**
  switch toggles it back on; the project's long-press sheet in the launcher
  exposes the same switch, so a hidden pill can always be restored.
- Host-owned preview app bars (e.g. `InterpreterErrorView`) set
  `automaticallyImplyLeading: false`; guest app bars keep their own leading.
- **Splash settles before evaluation.** `_launchProject` awaits
  `_awaitSplashSettled()` before `initInterpreter` / `evaluateBundle` so the
  UI-isolate evaluation does not freeze the entrance mid-slide.
- **Only restart/launch shows the splash**; hot reload keeps the live tree and
  adds no extra frame. `_restartApp` clears `isAppMounted`, paints splash, then
  evaluates (old tree torn down while its interpreter is still alive).
- **Patch bundles keep the manifest metadata.** The fast AST hot-reload path
  fetches `/guest.ast.patch` without `/manifest.json`, so
  `ProjectBundle.withMetadataFrom` copies app name, version, splash, icon, and
  `profileEnabled` from the bundle being updated. Without it DevTools shows the
  "DartNative App" placeholder after the first reload.
- **Pre-first-frame failures are load failures** → full-screen
  `InterpreterErrorView` via `_failGuestLoad` (idempotent; drops the broken
  widget). `_guestRendered` flips two frames after publish.
- **Post-render blank builds keep the banner**; proxies report via
  `onGuestBlankBuild` then `onGuestError`. Tap opens the details view.
- **Recovery is not optimistic**: clear only on `onGuestRecovered`, or remount +
  two clean frames for stateless proxies. Failed reloads never clear a hard
  error. Blank proxies report once per distinct message.
- **Reloads copy `late` field values, not `LateVariable` wrappers**
  (`_transferStateFields` unwraps `.value`; uninitialized late without an
  initializer is skipped).
- **Actions**: Home pops guest routes then `/preview`. DevTools Reload restarts
  to root. Error-view Reload again hot-reloads the failing screen in place when
  mounted. Match `popUntil` with `ModalRoute.withName('/preview')` + `isFirst`
  — DartNative passes synthetic routes, not `PageRoute`.
- **One formatter** (`guest_error_format.dart`): `formatGuestError`,
  `summarizeGuestError`, `parseStackFrames`, `buildCopyText`, `logGuestError`.
  Store `PreviewState.errorMessage` + `errorType` (never raw `toString()`);
  add new host prefixes to `_kErrorNoisePrefixes`. The error view never logs.
- **`InterpreterErrorView`**: title is always "Unhandled Exception"; type or
  stage fills the subtitle. Stack is one horizontal scroll (`#N` gutter +
  member/location); theme colours, no per-row scroll views (they clip).
- **One theme, resolved inside the App tree.** `DartNativeGo.build` gives
  `App` `theme`/`darkTheme`/`themeMode` (native chrome + `Theme.of`), and every
  shell surface wraps in `ShellThemeScope`
  (`lib/src/theme/theme_providers.dart`): the launcher (`home`), the pushed
  preview route, and the DevTools overlay layer (`App.builder`). The scope reads
  `MediaQuery.platformBrightness` **inside `build`**, resolves `system` to a
  concrete light/dark mode (`resolveAppearance`) and hands that to
  `ShadcnTheme` — never `system`, and never a cached brightness.
  - The framework reads metrics from the platform *during a build*, so a value
    comparison cannot detect a device-theme change. The scope therefore forces a
    rebuild every 500 ms **while `system` is selected** (the poll stops for
    explicit modes) and rebuilds on `didChangePlatformBrightness`.
  - **Never pass `brightness:` to a `Scaffold`** in the shell: a Scaffold forces
    that brightness onto its subtree, so descendants and pushed routes read a
    pinned `MediaQuery` and the shell stops observing the device.
  - Never hoist `ShadcnTheme` above `App` (there is no MediaQuery up there).
  - Every pushed route needs its own scope: a native route is a separate screen
    and inherits nothing. `ThemeController` hydrates from `ThemeStorage` when its
    cache is cold rather than defaulting to `system`.
- **Host API.** The launcher does not take shell callbacks. It calls
  `DartGoHost` (`package:dngo_api/host_api.dart`, re-exported as
  `package:dartnative_go/host_api.dart`). The shell installs a
  `ShellHostBinding` in `initState`. Both interpreter engines bridge those
  library URIs (`kDartGoHostApiUris`), and the AST bundler skips them, so a
  guest that imports the API hits the shell instead of an empty binding.
  The UI package cannot depend on `dartnative_go` — the shell depends on
  the UI — so it imports `dngo_api` directly.
- **Preview the UI without a native rebuild.** From `pkgs/dngo_ui`,
  run `dngo start` and open that server in the already-built host. Saves
  hot-reload the launcher. Theme, discovery, open, DevTools, verbose,
  reload, and go-home call the shell through the bridge.
- **DevTools follow the UI that draws them.** `HostLauncher` renders the pill
  and sheet from `pkgs/dngo_ui`, and the launcher app bar carries no
  host actions (rescan, theme, mode, verbose, cache, reload, home live in the
  sheet). It renders them only while it is previewed: the shell's home route
  shows no pill, exactly as before, because `DartGoHost.isPreviewed` is `false`
  in the compiled facade and `true` through both bridges. The pill sits in a
  full-screen `Stack` above the launcher's `Scaffold`, not in its body: it
  positions itself with `MediaQuery` screen coordinates, and the body's origin
  sits below the app bar, which pushed the default bottom-right corner past the
  body's bottom edge (the pill never showed). The pill tracks the finger 1:1,
  stretches elastically past the safe area instead of stopping dead, and always
  springs to the nearer side edge when released, keeping the height it was
  dropped at. A previewing launcher calls
  `claimDevTools()` in `initState` and `releaseDevTools()` in `dispose`; the
  shell sets `_guestOwnsDevTools` (post-frame, because `initState` runs inside
  the shell's build) and hides its pill, sheet, and shake detector. The shell
  overlay remains the DevTools for other guest projects. Teardown resets the
  flag so the next project gets the shell overlay back.
- Settings storages (`ThemeStorage`, `ErrorDisplayStorage`,
  `RuntimeModeStorage`) share one pattern; new settings should follow it.
- Error display is a persisted mode: overlay banner (default) or full screen.
- Theme tokens live in `pkgs/dngo_ui/tool/shadcn_tokens.css`; from
  `pkgs/dngo_ui/` regenerate `lib/src/theme/shadcn_theme.dart` with
  `dart run tool/shadcn_to_dart.dart`, never hand-edit. The UI package is the
  single source of truth: `host_ui_theme.dart` aliases the generated
  `ShadcnThemeData` as `HostUiThemeData`.
