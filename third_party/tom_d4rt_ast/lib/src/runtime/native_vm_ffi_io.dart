import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

typedef _AllocCodeC = Pointer<Uint32> Function(Int32);
typedef _AllocCodeDart = Pointer<Uint32> Function(int);

typedef _Exec0C = Int64 Function(Pointer<Uint32>, Pointer<Int64>, Pointer<Int32>);
typedef _Exec0Dart = int Function(Pointer<Uint32>, Pointer<Int64>, Pointer<Int32>);

typedef _Exec1C =
    Int64 Function(Pointer<Uint32>, Pointer<Int64>, Int64, Pointer<Int32>);
typedef _Exec1Dart =
    int Function(Pointer<Uint32>, Pointer<Int64>, int, Pointer<Int32>);

typedef _Exec2C =
    Int64 Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Int64,
      Int64,
      Pointer<Int32>,
    );
typedef _Exec2Dart =
    int Function(Pointer<Uint32>, Pointer<Int64>, int, int, Pointer<Int32>);

typedef _Exec3C =
    Int64 Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Int64,
      Int64,
      Int64,
      Pointer<Int32>,
    );
typedef _Exec3Dart =
    int Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      int,
      int,
      int,
      Pointer<Int32>,
    );

typedef _ExecVtableC =
    Int64 Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Uint32>,
      Int32,
      Int32,
      Int64,
      Pointer<Int32>,
    );
typedef _ExecVtableDart =
    int Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Uint32>,
      int,
      int,
      int,
      Pointer<Int32>,
    );

typedef _ExecVtable2C =
    Int64 Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Uint32>,
      Int32,
      Int32,
      Int64,
      Int64,
      Pointer<Int32>,
    );
typedef _ExecVtable2Dart =
    int Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Uint32>,
      int,
      int,
      int,
      int,
      Pointer<Int32>,
    );

typedef _ExecVec1C =
    Int64 Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
      Int64,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Int32>,
    );
typedef _ExecVec1Dart =
    int Function(
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
      int,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Int32>,
    );

typedef _MallocC = Pointer<Void> Function(Int64);
typedef _MallocDart = Pointer<Void> Function(int);

typedef _ReadRegC = Int64 Function(Int32);
typedef _ReadRegDart = int Function(int);

/// Direct `dart:ffi` (`isLeaf: true`) bridge to `libd4rt_vm.so` / `.dylib`.
class NativeVmFfi {
  NativeVmFfi._();

  static bool _initialized = false;
  static bool _available = false;

  static late final _AllocCodeDart _allocCode;
  static late final _Exec0Dart _exec0;
  static late final _Exec1Dart _exec1;
  static late final _Exec2Dart _exec2;
  static late final _Exec3Dart _exec3;
  static late final _ExecVtableDart _execVtable;
  static _ExecVtable2Dart? _execVtable2;
  static late final _ExecVec1Dart _execVec1;
  static late final _MallocDart _malloc;
  static late final _ReadRegDart _readReg;
  static late final Pointer<Int32> _errPtr;
  static late final Pointer<Int64> _vecOutPtr;
  static late final Pointer<Int64> _vecOutLen;

  static bool get isAvailable {
    if (!_initialized) _init();
    return _available;
  }

  static void _init() {
    _initialized = true;
    final lib = _tryOpenLibrary();
    if (lib == null) return;
    try {
      _allocCode = lib.lookupFunction<_AllocCodeC, _AllocCodeDart>(
        'd4rt_vm_alloc_code',
        isLeaf: true,
      );
      _exec0 = lib.lookupFunction<_Exec0C, _Exec0Dart>(
        'd4rt_vm_exec0',
        isLeaf: true,
      );
      _exec1 = lib.lookupFunction<_Exec1C, _Exec1Dart>(
        'd4rt_vm_exec1',
        isLeaf: true,
      );
      _exec2 = lib.lookupFunction<_Exec2C, _Exec2Dart>(
        'd4rt_vm_exec2',
        isLeaf: true,
      );
      _exec3 = lib.lookupFunction<_Exec3C, _Exec3Dart>(
        'd4rt_vm_exec3',
        isLeaf: true,
      );
      _execVtable = lib.lookupFunction<_ExecVtableC, _ExecVtableDart>(
        'd4rt_vm_exec_vtable',
        isLeaf: true,
      );
      // Optional (newer libd4rt_vm): two-arg vtable entry for modules that
      // marshal a `this` List<int> field. Absent in older binaries.
      try {
        _execVtable2 = lib.lookupFunction<_ExecVtable2C, _ExecVtable2Dart>(
          'd4rt_vm_exec_vtable2',
          isLeaf: true,
        );
      } catch (_) {
        _execVtable2 = null;
      }
      _execVec1 = lib.lookupFunction<_ExecVec1C, _ExecVec1Dart>(
        'd4rt_vm_exec_vec1',
        isLeaf: true,
      );
      _malloc = lib.lookupFunction<_MallocC, _MallocDart>(
        'd4rt_vm_malloc',
        isLeaf: true,
      );
      _readReg = lib.lookupFunction<_ReadRegC, _ReadRegDart>(
        'd4rt_vm_read_reg',
        isLeaf: true,
      );
      _errPtr = _malloc(4).cast<Int32>();
      _errPtr.value = 0;
      _vecOutPtr = _malloc(8).cast<Int64>();
      _vecOutLen = _malloc(8).cast<Int64>();
      _available = true;
    } catch (_) {
      _available = false;
    }
  }

  static DynamicLibrary? _tryOpenLibrary() {
    final envPath = Platform.environment['D4RT_VM_LIB'];
    final candidates = <String>[
      if (envPath != null && envPath.isNotEmpty) envPath,
      if (Platform.isLinux) ...[
        'libd4rt_vm.so',
        'third_party/tom_d4rt_ast/native/libd4rt_vm.so',
        '${Directory.current.path}/third_party/tom_d4rt_ast/native/libd4rt_vm.so',
      ],
      if (Platform.isMacOS || Platform.isIOS) ...[
        'd4rt_vm.framework/d4rt_vm',
        'libd4rt_vm.dylib',
        'third_party/tom_d4rt_ast/native/libd4rt_vm.dylib',
      ],
    ];
    for (final path in candidates) {
      try {
        return DynamicLibrary.open(path);
      } catch (_) {}
    }
    try {
      return DynamicLibrary.process();
    } catch (_) {
      return null;
    }
  }

  /// Allocates a bytecode buffer with magic+length header for optional JIT.
  static Object? allocCode(Uint32List data) {
    if (!isAvailable) return null;
    final n = data.length;
    final ptr = _allocCode(n);
    if (ptr.address == 0) return null;
    if (n > 0) ptr.asTypedList(n).setAll(0, data);
    return ptr;
  }

  static Object? allocU32(Uint32List data) {
    if (!isAvailable) return null;
    final n = data.length;
    final ptr = _malloc((n == 0 ? 1 : n) * 4).cast<Uint32>();
    if (n > 0) ptr.asTypedList(n).setAll(0, data);
    return ptr;
  }

  static Object? allocI64(Int64List data) {
    if (!isAvailable) return null;
    final n = data.length;
    final ptr = _malloc((n == 0 ? 1 : n) * 8).cast<Int64>();
    if (n > 0) ptr.asTypedList(n).setAll(0, data);
    return ptr;
  }

  static Object? allocScratchI64(int length) {
    if (!isAvailable) return null;
    return _malloc((length == 0 ? 1 : length) * 8).cast<Int64>();
  }

  @pragma('vm:prefer-inline')
  static Int64List asI64View(Object buf, int cap) =>
      (buf as Pointer<Int64>).asTypedList(cap);

  @pragma('vm:prefer-inline')
  static void copyListToI64View(List src, Int64List view, int n) {
    if (src is Int64List) {
      view.setRange(0, n, src);
    } else if (src is List<int>) {
      var i = 0;
      final limit = n - 3;
      while (i < limit) {
        view[i] = src[i];
        view[i + 1] = src[i + 1];
        view[i + 2] = src[i + 2];
        view[i + 3] = src[i + 3];
        i += 4;
      }
      while (i < n) {
        view[i] = src[i];
        i++;
      }
    } else {
      for (var i = 0; i < n; i++) {
        view[i] = src[i] as int;
      }
    }
  }

  @pragma('vm:prefer-inline')
  static void copyI64ViewToList(Int64List view, List dst, int n) {
    if (dst is Int64List) {
      dst.setRange(0, n, view);
    } else {
      var i = 0;
      final limit = n - 3;
      while (i < limit) {
        dst[i] = view[i];
        dst[i + 1] = view[i + 1];
        dst[i + 2] = view[i + 2];
        dst[i + 3] = view[i + 3];
        i += 4;
      }
      while (i < n) {
        dst[i] = view[i];
        i++;
      }
    }
  }

  @pragma('vm:prefer-inline')
  static void copyListToI64(List src, Object buf) {
    final n = src.length;
    copyListToI64View(src, (buf as Pointer<Int64>).asTypedList(n), n);
  }

  @pragma('vm:prefer-inline')
  static void copyI64ToList(Object buf, List dst) {
    final n = dst.length;
    copyI64ViewToList((buf as Pointer<Int64>).asTypedList(n), dst, n);
  }

  @pragma('vm:prefer-inline')
  static List<int> execVec1AndCopyOut(
    Object code,
    Object consts,
    Object inBuf,
    int inLen,
  ) {
    _execVec1(
      code as Pointer<Uint32>,
      consts as Pointer<Int64>,
      inBuf as Pointer<Int64>,
      inLen,
      _vecOutPtr,
      _vecOutLen,
      _errPtr,
    );
    if (_errPtr.value != 0) return const <int>[];
    final outLen = _vecOutLen.value;
    if (outLen <= 0) return <int>[];
    final outPtr = Pointer<Int64>.fromAddress(_vecOutPtr.value);
    final view = outPtr.asTypedList(outLen);
    return List<int>.generate(outLen, (i) => view[i], growable: true);
  }

  @pragma('vm:prefer-inline')
  static int pointerAddress(Object ptr) => (ptr as Pointer).address;

  static Object dataPtrFromAddress(int addr) =>
      Pointer<Int64>.fromAddress(addr);

  static void writeI64At(Object ptr, int index, int value) {
    (ptr as Pointer<Int64>)[index] = value;
  }

  @pragma('vm:prefer-inline')
  static int exec0(Object code, Object consts) =>
      _exec0(code as Pointer<Uint32>, consts as Pointer<Int64>, _errPtr);

  @pragma('vm:prefer-inline')
  static int exec1(Object code, Object consts, int a0) =>
      _exec1(code as Pointer<Uint32>, consts as Pointer<Int64>, a0, _errPtr);

  @pragma('vm:prefer-inline')
  static int exec2(Object code, Object consts, int a0, int a1) => _exec2(
    code as Pointer<Uint32>,
    consts as Pointer<Int64>,
    a0,
    a1,
    _errPtr,
  );

  @pragma('vm:prefer-inline')
  static int exec3(Object code, Object consts, int a0, int a1, int a2) =>
      _exec3(
        code as Pointer<Uint32>,
        consts as Pointer<Int64>,
        a0,
        a1,
        a2,
        _errPtr,
      );

  @pragma('vm:prefer-inline')
  static int execVtable(
    Object code,
    Object consts,
    Object? vtable,
    int vtableStride,
    int vtableLen,
    int a0,
  ) => _execVtable(
    code as Pointer<Uint32>,
    consts as Pointer<Int64>,
    vtable == null ? nullptr : vtable as Pointer<Uint32>,
    vtableStride,
    vtableLen,
    a0,
    _errPtr,
  );

  /// Whether the loaded library exports `d4rt_vm_exec_vtable2`.
  static bool get hasExecVtable2 => _execVtable2 != null;

  @pragma('vm:prefer-inline')
  static int execVtable2(
    Object code,
    Object consts,
    Object? vtable,
    int vtableStride,
    int vtableLen,
    int a0,
    int a1,
  ) => _execVtable2!(
    code as Pointer<Uint32>,
    consts as Pointer<Int64>,
    vtable == null ? nullptr : vtable as Pointer<Uint32>,
    vtableStride,
    vtableLen,
    a0,
    a1,
    _errPtr,
  );

  @pragma('vm:prefer-inline')
  static int readReg(int idx) => _readReg(idx);

  @pragma('vm:prefer-inline')
  static int get lastError => _errPtr.value;
}
