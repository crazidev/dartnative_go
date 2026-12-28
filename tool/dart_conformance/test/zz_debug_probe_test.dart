import 'dart:io';

import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<String> runSnippet(String name, String source) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tmp = Directory.systemTemp.createTempSync('dn_probe_');
  try {
    final file = File(p.join(tmp.path, 'sample_test.dart'));
    file.writeAsStringSync(source);
    final res = await runLanguageTestOnInterpreter(
      LanguageTestCase(
        id: 'language/sample/sample_test',
        category: 'sample',
        filePath: file.path,
        relativePath: 'sample_test.dart',
        source: source,
      ),
      bundler: bundler,
    );
    return '$name => ${res.status.wireName} | ${res.errorDetail ?? ''}';
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  test('probe all', () async {
    final out = <String>[];
    // 1. regress10321 core
    out.add(await runSnippet('r10321', r'''
import 'package:expect/expect.dart';
var global = 54;
class A {
  int a = 0;
  int b = 42;
  final int c = global;
  foo() {
    int start = a - 1;
    a = 54;
    if (b == 42) { b = 32; } else { b = 42; }
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    // 1b. without if
    out.add(await runSnippet('r10321-noif', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    a = 54;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    // 1c. plain local
    out.add(await runSnippet('plain-local', r'''
import 'package:expect/expect.dart';
void main() {
  int a = 0;
  int start = a - 1;
  a = 54;
  Expect.equals(-1, start);
}
'''));
    // 2. not_assigned f<int?>
    out.add(await runSnippet('f-nullable', r'''
import 'package:expect/expect.dart';
void main() {
  f<int?>(null);
  f<int>(0);
}
f<T>(T a) { T v = a; Expect.equals(a, v); }
'''));
    // 3. null is T with T=int?
    out.add(await runSnippet('null-is-T', r'''
import 'package:expect/expect.dart';
class A<T> { bool test() => null is T; }
class B<T> extends A<T?> {}
void main() { Expect.isTrue(B<int>().test()); }
'''));
    // 4. nullable list type
    out.add(await runSnippet('nullable-list', r'''
import 'package:expect/expect.dart';
void main() {
  var x1 = <int?>[null];
  Expect.type<List<int?>>(x1);
  Expect.notType<List<int>>(x1);
}
'''));
    // 5. cascade null shorting pieces
    out.add(await runSnippet('cascade-idx', r'''
import 'package:expect/expect.dart';
class D { D g() => this; bool? operator [](String s) => true; }
class C { D? f() => D(); }
void main() {
  var x = C();
  x..f()!.g()['Hi!']!;
}
'''));
    out.add(await runSnippet('cascade-short1', r'''
class D { void f([Object? v]) {} D get d => this; }
class C<T> { final T _t; T get t => _t; C(this._t); }
void testIt(C<D?> c) {
  c.._t?.f().._t;
}
void main() { testIt(C<D?>(D())); }
'''));
    out.add(await runSnippet('cascade-short2', r'''
class D { void f([Object? v]) {} D get d => this; D operator [](int i) => this; }
class C<T> { final T _t; T get t => _t; C(this._t); }
void testIt(C<D?> c) {
  c.._t?.d.f().._t;
}
void main() { testIt(C<D?>(D())); }
'''));
    out.add(await runSnippet('cascade-short3', r'''
class D { void f([Object? v]) {} D operator [](int i) => this; }
class C<T> { final T _t; C(this._t); }
void testIt(C<D?> c) {
  c.._t?[0].f().._t;
}
void main() { testIt(C<D?>(D())); }
'''));
    // 6. boolean conditional fast path
    out.add(await runSnippet('cond-null', r'''
import 'package:expect/expect.dart';
void main() {
  dynamic x = null;
  Expect.throwsTypeError(() => x ? 1 : 0);
}
'''));
    // 7. late global no-init read
    out.add(await runSnippet('late-global', r'''
import 'package:expect/expect.dart';
late int v;
late final int fv = 123;
void main() {
  Expect.throws<Error>(() => v);
  v = 456;
  Expect.equals(456, v);
  Expect.throws<Error>(() { fv = 456; });
}
'''));
    // 8. call via nsm only
    out.add(await runSnippet('nsm-call', r'''
import 'package:expect/expect.dart';
class A2 { int noSuchMethod(Invocation i) { return 42; } }
class B { dynamic foo; }
void main() {
  var b = B(); b.foo = A2();
  Expect.equals(42, b.foo(1, 2, 3));
}
'''));
    out.add(await runSnippet('r10321-readfirst', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    Expect.equals(-1, start);
    a = 54;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-copyfield', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    int start = a;
    a = 54;
    Expect.equals(0, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-var', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    var start = a - 1;
    a = 54;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-otherfield', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  int b = 42;
  foo() {
    int start = b - 1;
    a = 54;
    Expect.equals(41, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-assignother', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  int b = 42;
  foo() {
    int start = a - 1;
    b = 54;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-compound', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    a++;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-sideeffects', r'''
import 'package:expect/expect.dart';
int calls = 0;
int init() { calls++; return 0; }
int setv() { calls += 10; return 54; }
class A {
  int a = 0;
  foo() {
    int start = a - 1 + init();
    a = setv();
    Expect.equals(-1, start);
    Expect.equals(11, calls);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-printdup', r'''
import 'package:expect/expect.dart';
List<String> log = [];
void mark(String s) { log.add(s); }
class A {
  int a = 0;
  foo() {
    mark('init');
    int start = a - 1;
    mark('after-init');
    a = 54;
    mark('after-assign');
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); Expect.listEquals(['init','after-init','after-assign'], log); }
'''));
    for (var i = 0; i < 11; i++) {
      out.add(await runSnippet('boolconstruct-$i', '''
import 'package:expect/expect.dart';
void main() {
  dynamic value = null;
  Expect.throwsTypeError(() {
    switch ($i) {
      case 0: if (value) {}
      case 1: [if (value) 3];
      case 2: value ? 3 : 4;
      case 3: while (value) { break; }
      case 4: do {} while (value);
      case 5: value || true;
      case 6: value && true;
      case 7: false || value;
      case 8: true && value;
      case 9: for (int i = 0; value; i++) { break; }
      case 10: [for (int i = 0; value; i++) 3];
    }
  });
}
'''));
    }
    out.add(await runSnippet('bool-lib-null', r'''
import 'package:expect/expect.dart';
void expectOk(void Function() f) { f(); }
void check<T>(void Function(T, int) test, T value, void Function(void Function()) expectation) {
  for (int i = 0; i < 11; i++) {
    expectation(() => test(value, i));
  }
}
void dynamicAsBoolean(dynamic value, int index) {
  switch (index) {
    case 0: if (value) {}
    case 1: [if (value) 3];
    case 2: value ? 3 : 4;
    case 3: while (value) { break; }
    case 4: do {} while (value);
    case 5: value || true;
    case 6: value && true;
    case 7: false || value;
    case 8: true && value;
    case 9: for (int i = 0; value; i++) { break; }
    case 10: [for (int i = 0; value; value = false) 3];
  }
}
void main() {
  check(dynamicAsBoolean, null, Expect.throwsTypeError);
  check(dynamicAsBoolean, "", Expect.throwsTypeError);
  check(dynamicAsBoolean, "true", Expect.throwsTypeError);
  check(dynamicAsBoolean, 0, Expect.throwsTypeError);
  check(dynamicAsBoolean, 1, Expect.throwsTypeError);
  check(dynamicAsBoolean, [true], Expect.throwsTypeError);
}
'''));
    out.add(await runSnippet('bool-lib-full', r'''
import 'package:expect/expect.dart';
void expectOk(void Function() f) { f(); }
final int constructsTested = 11;
void check<T>(void Function(T, int) test, T value, void Function(void Function()) expectation) {
  for (int i = 0; i < constructsTested; i++) {
    expectation(() => test(value, i));
  }
}
void booleanAsBoolean(bool value, int index) {
  switch (index) {
    case 0: if (value) {}
    case 1: [if (value) 3];
    case 2: value ? 3 : 4;
    case 3: while (value) { break; }
    case 4: var done = false; do { if (done) break; done = true; } while (value);
    case 5: value || true;
    case 6: value && true;
    case 7: false || value;
    case 8: true && value;
    case 9: for (int i = 0; value; i++) { break; }
    case 10: [for (int i = 0; value; value = false) 3];
  }
}
void dynamicAsBoolean(dynamic value, int index) {
  switch (index) {
    case 0: if (value) {}
    case 1: [if (value) 3];
    case 2: value ? 3 : 4;
    case 3: while (value) { break; }
    case 4: var done = false; do { if (done) break; done = true; } while (value);
    case 5: value || true;
    case 6: value && true;
    case 7: false || value;
    case 8: true && value;
    case 9: for (int i = 0; value; i++) { break; }
    case 10: [for (int i = 0; value; value = false) 3];
  }
}
void main() {
  check(booleanAsBoolean, true, expectOk);
  check(booleanAsBoolean, false, expectOk);
  check(dynamicAsBoolean, null, Expect.throwsTypeError);
  check(dynamicAsBoolean, true, expectOk);
  check(dynamicAsBoolean, false, expectOk);
  check(dynamicAsBoolean, "", Expect.throwsTypeError);
  check(dynamicAsBoolean, "true", Expect.throwsTypeError);
  check(dynamicAsBoolean, "null", Expect.throwsTypeError);
  check(dynamicAsBoolean, "undefined", Expect.throwsTypeError);
  check(dynamicAsBoolean, 0, Expect.throwsTypeError);
  check(dynamicAsBoolean, 1, Expect.throwsTypeError);
  check(dynamicAsBoolean, [true], Expect.throwsTypeError);
}
'''));
    out.add(await runSnippet('bool-case4full', r'''
import 'package:expect/expect.dart';
void main() {
  dynamic value = null;
  Expect.throwsTypeError(() {
    var done = false;
    do { if (done) break; done = true; } while (value);
  });
}
'''));
    out.add(await runSnippet('bool-case10full', r'''
import 'package:expect/expect.dart';
void main() {
  dynamic value = null;
  Expect.throwsTypeError(() {
    [for (int i = 0; value; value = false) 3];
  });
}
'''));
    out.add(await runSnippet('bool-case4viafn', r'''
import 'package:expect/expect.dart';
void f(dynamic value, int index) {
  switch (index) {
    case 4: var done = false; do { if (done) break; done = true; } while (value);
  }
}
void main() {
  Expect.throwsTypeError(() => f(null, 4));
}
'''));
    out.add(await runSnippet('r10321-return', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  int foo() {
    int start = a - 1;
    a = 54;
    return start;
  }
}
void main() { Expect.equals(-1, A().foo()); }
'''));
    out.add(await runSnippet('r10321-throwcheck', r'''
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    a = 54;
    if (start != -1) throw 'bad start=$start a=$a';
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-expectsingle', r'''
import 'package:expect/expect.dart';
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    a = 54;
    Expect.equals(-1, start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('r10321-plaincall', r'''
import 'package:expect/expect.dart';
void check(int v) { Expect.equals(-1, v); }
class A {
  int a = 0;
  foo() {
    int start = a - 1;
    a = 54;
    check(start);
  }
}
void main() { A().foo(); }
'''));
    out.add(await runSnippet('is-list-int', r'''
import 'package:expect/expect.dart';
void main() {
  var x1 = <int?>[null];
  Expect.isTrue(x1 is List<int?>);
  Expect.isFalse(x1 is List<int>);
  var x3 = <List<int>?>[null];
  Expect.isTrue(x3 is List<List<int>?>);
  Expect.isFalse(x3 is List<List<int>>);
}
'''));
    out.add(await runSnippet('is-null-T-nonnull', r'''
import 'package:expect/expect.dart';
class A<T> { bool test(Object? v) => v is T; }
class B<T> extends A<T?> {}
void main() {
  var b = B<int>();
  Expect.isTrue(b.test(null));
  Expect.isTrue(b.test(3));
  Expect.isFalse(b.test("s"));
}
'''));
    out.add(await runSnippet('late-global-read', r'''
import 'package:expect/expect.dart';
late int v;
void main() {
  Expect.throws<Error>(() => v);
}
'''));
    out.add(await runSnippet('late-global-finalassign', r'''
import 'package:expect/expect.dart';
late final int fv = 123;
void main() {
  Expect.equals(123, fv);
  Expect.throws<Error>(() { fv = 456; });
  Expect.equals(123, fv);
}
'''));
    out.add(await runSnippet('late-global-noinit-assign', r'''
import 'package:expect/expect.dart';
late int v;
void main() {
  Expect.throws<Error>(() => v);
  v = 456;
  Expect.equals(456, v);
}
'''));
    out.add(await runSnippet('super-eq', r'''
import 'package:expect/expect.dart';
Object? callArg;
class BaseObject {
  bool operator ==(Object other) { callArg = other; return false; }
}
class DerivedObject extends BaseObject {
  void test() {
    Object? nonNull = 0;
    Expect.isFalse(super == nonNull);
    Expect.equals(0, callArg);
    Expect.isFalse(super == null);
    Expect.equals(0, callArg);
  }
}
void main() { DerivedObject().test(); }
'''));
    out.add(await runSnippet('trycatch-var', r'''
void g() {}
void main() {
  int v;
  try {
    g();
    v = 0;
  } catch (_) {}
  v;
}
'''));
    out.add(await runSnippet('is-type-literal', r'''
import 'package:expect/expect.dart';
class Bar { Type field; Bar(this.field); foo() => field; }
void main() {
  dynamic topLevel = Bar(String).foo();
  Expect.isTrue(topLevel is Type);
}
'''));
    out.add(await runSnippet('late-global-capture', r'''
import 'package:expect/expect.dart';
late int v;
late int w = 42;
void main() {
  Object? captured = 'nothing';
  try { v; } catch (e) { captured = '${e.runtimeType}:$e'; }
  Expect.equals('nothing', captured);
}
'''));
    out.add(await runSnippet('late-global-capture2', r'''
import 'package:expect/expect.dart';
late int v;
void main() {
  Object? captured = 'nothing';
  try { print(v); } catch (e) { captured = '${e.runtimeType}'; }
  Expect.equals('nothing', captured);
}
'''));
    final unit = ConformanceBundler.parseSource(
      'late int v;\nlate int w = 42;\nint x;\nlate final int y;\nvoid main() {}\n',
      pathHint: 'probe.dart',
    );
    final dump = unit.declarations.map((d) {
      final j = d.toJson();
      return '${d.runtimeType}:${j['variables']?['isLate']}:${j['variables']?['isFinal']}';
    }).join(' | ');
    out.add('dump-isLate => $dump');
    out.add(await runSnippet('late-global-direct', r'''
import 'package:expect/expect.dart';
late int v;
void main() {
  Expect.equals('x', v);
}
'''));
    out.add(await runSnippet('late-global-viafn', r'''
import 'package:expect/expect.dart';
late int v;
int readV() => v;
void main() {
  Expect.equals('x', readV());
}
'''));
    out.add(await runSnippet('late-global-assign-first', r'''
import 'package:expect/expect.dart';
late int v;
void main() {
  v = 456;
  Expect.equals(456, v);
  Expect.equals('x', v);
}
'''));
    expect(out.join('\n'), contains('ALLPASSMARKER'));
  });
}
