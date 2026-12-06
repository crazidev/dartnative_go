import 'package:dartnative_go/src/client/agent_banner_storage.dart';
import 'package:test/test.dart';

void main() {
  setUp(() => AgentBannerStorage.resetForTesting());
  tearDown(() => AgentBannerStorage.resetForTesting());

  group('AgentBannerStorage', () {
    test('defaults to enabled when nothing is saved', () async {
      expect(AgentBannerStorage.currentEnabled, isTrue);
      expect(await AgentBannerStorage.loadEnabled(), isTrue);
    });

    test('remembers a disabled choice in memory', () async {
      await AgentBannerStorage.saveEnabled(false);
      expect(AgentBannerStorage.currentEnabled, isFalse);
      expect(await AgentBannerStorage.loadEnabled(), isFalse);
    });

    test('resetForTesting restores the default', () async {
      await AgentBannerStorage.saveEnabled(false);
      AgentBannerStorage.resetForTesting();
      expect(AgentBannerStorage.currentEnabled, isTrue);
    });
  });
}
