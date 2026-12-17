/// Product flags shared by the dev server and the shell.
library;

/// Remote agent control stays off until it is fully tested.
///
/// While this is false the dev server refuses screenshot, agent banner,
/// notify, log pull, and HTTP reload/restart (`403 agentic_control_disabled`).
/// The shell hides those controls. Background keep-alive and shake-to-show
/// DevTools are not part of this flag.
///
/// Turn the surface back on with `--dart-define=DNGO_AGENTIC_CONTROL=true`
/// on both the `dngo` CLI and the shell.
const bool kAgenticRemoteControlEnabled = bool.fromEnvironment(
  'DNGO_AGENTIC_CONTROL',
);
