import 'package:dartnative/dartnative.dart';
import 'package:dngo_ui/src/learn/basic_examples.dart';
import 'package:dngo_ui/src/learn/learn_widgets.dart';
import 'package:dngo_ui/src/learn/plugin_examples.dart';
import 'package:test/test.dart';

void main() {
  group('Learn catalog entries', () {
    test('provides all 7 requested interactive Basic examples', () {
      final basics = buildBasicLearnExamples();
      expect(
        basics.map((e) => e.id).toList(),
        equals([
          'container',
          'row_column',
          'expanded_text',
          'bottomsheet',
          'dialog',
          'confirmation_dialog',
          'sidebar',
        ]),
      );

      for (final entry in basics) {
        expect(entry.title, isNotEmpty);
        expect(entry.subtitle, isNotEmpty);
        expect(entry.description, isNotEmpty);
        expect(entry.category, equals(LearnCategory.basics));
        expect(entry.packageName, isNull);
        expect(entry.builder('dark'), isA<Widget>());
      }
    });

    test('provides Camera, Media Picker, Notifications and other plugins', () {
      final plugins = buildPluginLearnExamples();
      final ids = plugins.map((e) => e.id).toSet();
      expect(
        ids,
        containsAll([
          'plugin_camera',
          'plugin_media_picker',
          'plugin_notifications',
          'plugin_share',
          'plugin_webview',
          'plugin_connectivity',
          'plugin_local_auth',
          'plugin_url_launcher',
          'plugin_quick_actions',
          'plugin_shared_preferences',
        ]),
      );

      for (final entry in plugins) {
        expect(entry.title, isNotEmpty);
        expect(entry.subtitle, isNotEmpty);
        expect(entry.description, isNotEmpty);
        expect(entry.category, equals(LearnCategory.plugins));
        expect(entry.packageName, isNotNull);
        expect(entry.packageName, isNotEmpty);
        expect(entry.builder('light'), isA<Widget>());
      }
    });

    test('escapeDartSingleQuoted escapes quotes, slashes and newlines', () {
      expect(
        escapeDartSingleQuoted("It's a \\test\nline"),
        equals(r"It\'s a \\test\nline"),
      );
    });
  });
}
