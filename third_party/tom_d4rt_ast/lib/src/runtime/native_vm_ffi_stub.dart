import 'dart:typed_data';

/// Stub FFI bridge for platforms without `dart:ffi` (e.g. Web).
class NativeVmFfi {
  NativeVmFfi._();

  static bool get isAvailable => false;

  static Object? allocCode(Uint32List data) => null;
  static Object? allocU32(Uint32List data) => null;
  static Object? allocI64(Int64List data) => null;
  static Object? allocScratchI64(int length) => null;
  static Int64List asI64View(Object buf, int cap) => Int64List(0);
  static void copyListToI64View(List src, Int64List view, int n) {}
  static void copyI64ViewToList(Int64List view, List dst, int n) {}
  static void copyListToI64(List src, Object buf) {}
  static void copyI64ToList(Object buf, List dst) {}
  static List<int> execVec1AndCopyOut(
    Object code,
    Object consts,
    Object inBuf,
    int inLen,
  ) => const <int>[];
  static int exec0(Object code, Object consts) => 0;
  static int exec1(Object code, Object consts, int a0) => 0;
  static int exec2(Object code, Object consts, int a0, int a1) => 0;
  static int exec3(Object code, Object consts, int a0, int a1, int a2) => 0;
  static int execVtable(
    Object code,
    Object consts,
    Object? vtable,
    int vtableStride,
    int vtableLen,
    int a0,
  ) => 0;
  static bool get hasExecVtable2 => false;
  static int execVtable2(
    Object code,
    Object consts,
    Object? vtable,
    int vtableStride,
    int vtableLen,
    int a0,
    int a1,
  ) => 0;
  static int pointerAddress(Object ptr) => 0;
  static Object dataPtrFromAddress(int addr) => Object();
  static void writeI64At(Object ptr, int index, int value) {}
  static int readReg(int idx) => 0;
  static int get lastError => 0;
}
