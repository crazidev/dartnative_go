import 'package:dartnative_go/src/client/devtool_visibility_storage.dart';
import 'package:test/test.dart';

void main() {
  setUp(() => DevtoolVisibilityStorage.resetForTesting());
  tearDown(() => DevtoolVisibilityStorage.resetForTesting());

  group('DevtoolVisibilityStorage', () {
    test('every project is visible by default', () {
      expect(
        DevtoolVisibilityStorage.isVisible('http://10.0.0.8:8088'),
        isTrue,
      );
    });

    test('hiding one project leaves the others visible', () async {
      const hidden = 'http://10.0.0.8:8088';
      const other = 'http://10.0.0.9:8088';

      await DevtoolVisibilityStorage.setHidden(hidden, true);

      expect(DevtoolVisibilityStorage.isHidden(hidden), isTrue);
      expect(DevtoolVisibilityStorage.isVisible(other), isTrue);
    });

    test('showing a hidden project removes it again', () async {
      const url = 'http://10.0.0.8:8088';

      await DevtoolVisibilityStorage.setHidden(url, true);
      await DevtoolVisibilityStorage.setHidden(url, false);

      expect(DevtoolVisibilityStorage.isVisible(url), isTrue);
    });

    test('keys normalize whitespace and trailing slashes', () async {
      await DevtoolVisibilityStorage.setHidden('http://10.0.0.8:8088/', true);

      expect(
        DevtoolVisibilityStorage.isHidden(' http://10.0.0.8:8088  '),
        isTrue,
      );
      expect(DevtoolVisibilityStorage.keyFor('http://x:1//'), 'http://x:1');
    });

    test('empty urls are never hidden', () async {
      await DevtoolVisibilityStorage.setHidden('', true);
      expect(DevtoolVisibilityStorage.isHidden(''), isFalse);
    });

    test('loadHidden returns the in-memory set', () async {
      await DevtoolVisibilityStorage.setHidden('http://a:1', true);
      final hidden = await DevtoolVisibilityStorage.loadHidden();
      expect(hidden, contains('http://a:1'));
    });
  });
}
