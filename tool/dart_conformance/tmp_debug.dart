import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tests = discoverLanguageTests(sdkCache, filter: args[0]);
  for (final tc in tests) {
    if (tc.isSkipped) continue;
    final res = await runLanguageTestOnInterpreter(tc, bundler: bundler);
    print('${tc.id}: ${res.status}');
    if (res.status != TestStatus.pass) {
      print('SIG: ${res.errorSignature}');
      print('DETAIL: ${res.errorDetail}');
    }
  }
}
