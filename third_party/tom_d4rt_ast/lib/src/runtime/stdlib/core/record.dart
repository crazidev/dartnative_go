import 'package:tom_d4rt_ast/runtime.dart';

class RecordCore {
  static BridgedClass get definition => BridgedClass(
    nativeType: Record,
    name: 'Record',
    isAssignable: (v) => v is Record || v is InterpretedRecord,
    typeParameterCount: 0,
    constructors: {},
    methods: {},
    getters: {},
  );
}
