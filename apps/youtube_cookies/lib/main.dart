import 'package:dartnative/dartnative.dart';
import 'package:youtube_cookies/youtube_session_screen.dart';

import 'dartnative_plugin_registrant.dart';

void main() {
  DartNativePluginRegistrant.registerAll();
  runApp(const YoutubeCookiesApp());
}

class YoutubeCookiesApp extends StatelessWidget {
  const YoutubeCookiesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const YoutubeSessionScreen();
  }
}
