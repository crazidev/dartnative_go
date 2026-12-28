import 'dart:io';

import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Top application bar for the DartNative Go launcher.
///
/// Returns a bridged [AppBar] rather than a custom [PreferredSizeWidget].
/// The guest interpreter only wraps [StatelessWidget] and [StatefulWidget]
/// subclasses, so a custom app bar cannot be passed to [Scaffold.appBar].
///
/// Host actions (theme, mode, verbose, cache, reload, home, rescan) live in the
/// floating DevTools pill and sheet, not in a menu here, so the UI package can
/// be previewed and edited as one piece.
AppBar buildLauncherAppBar(
  BuildContext context, {
  String title = 'DartNative Go',
  Function? onScanQr,
}) {
  return AppBar(
    key: ValueKey('launcher-appbar-$title'),
    brightness: context.theme.brightness,
    backgroundColor: Platform.isAndroid ? context.theme.background : null,
    automaticallyImplyLeading: false,
    centerTitle: false,
    titleGlassBackground: true,
    actions: [
      if (onScanQr != null)
        BarButtonItem(
          icon: 'qrcode.viewfinder',
          fontIcon: CupertinoIcons.qrcode_viewfinder,
          titleStyle: TextStyle(color: context.theme.foreground),
          onPressed: () => onScanQr(),
        ),
    ],
    title: Text(
      title,
      key: ValueKey('launcher-title-$title'),
      style: TextStyle(
        color: context.theme.foreground,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
    largeTitle: Text(
      title,
      key: ValueKey('launcher-large-title-$title'),
      style: TextStyle(
        color: context.theme.foreground,
        fontSize: Platform.isAndroid ? 28 : 34,
        fontWeight: Platform.isAndroid ? FontWeight.w400 : FontWeight.bold,
      ),
    ),
  );
}
