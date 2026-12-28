import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

class V extends GeneralizingAstVisitor<void> {
  @override
  void visitNode(AstNode node) {
    if (node is Expression) {
      print('${node.runtimeType} @${node.offset}:${node.length} -> ${node.toSource()}');
    }
    super.visitNode(node);
  }
}
void main() {
  final r = parseString(content: '''
extension E on String { int get p => 1; int m(int x) => x; }
void main() {
  String? s = '';
  E(s)?.p;
  E(s)?.m(1);
  E(s)?.p.toString();
  E(s)?.p = 2;
}
''', featureSet: FeatureSet.latestLanguageVersion(), throwIfDiagnostics: false);
  r.unit.accept(V());
}
