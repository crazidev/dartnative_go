// d4rt_vm.cpp — High-performance C++ VM for tom_d4rt_ast via dart:ffi (isLeaf).
//
// Two execution engines sharing the exact same 32-bit register bytecode:
//   1. App-Store-safe `[[clang::musttail]]` (+ `preserve_none` on Clang 19+)
//      threaded interpreter (used on iOS and whenever JIT is disabled).
//   2. Optional x86-64 / ARM64 (AArch64) baseline JIT compiler
//      (Linux/Android/macOS/iOS Simulator; compiled out on real iOS devices or
//      when `D4RT_VM_NO_JIT=1`), compiling bytecode directly to native machine
//      code using hardware `call`/`bl`+`ret` and unboxed 64-bit registers.

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if defined(__clang__)
#define MUSTTAIL [[clang::musttail]]
#if __has_attribute(preserve_none)
#define PRESERVE_NONE __attribute__((preserve_none))
#else
#define PRESERVE_NONE
#endif
#else
#define MUSTTAIL
#define PRESERVE_NONE
#endif

#if defined(__x86_64__) && !defined(D4RT_VM_NO_JIT) && \
    (defined(__linux__) || (defined(__APPLE__) && (!TARGET_OS_IPHONE || TARGET_OS_SIMULATOR)))
#define D4RT_HAS_X64_JIT 1
#else
#define D4RT_HAS_X64_JIT 0
#endif

#if defined(__aarch64__) && !defined(D4RT_VM_NO_JIT) && \
    (defined(__linux__) || (defined(__APPLE__) && (!TARGET_OS_IPHONE || TARGET_OS_SIMULATOR)))
#define D4RT_HAS_ARM64_JIT 1
#else
#define D4RT_HAS_ARM64_JIT 0
#endif

#if D4RT_HAS_X64_JIT || D4RT_HAS_ARM64_JIT
#include <sys/mman.h>
#include <vector>
#if defined(__APPLE__) && D4RT_HAS_ARM64_JIT
#include <libkern/OSCacheControl.h>
#include <pthread.h>
#endif
#endif

namespace {

enum Op : uint8_t {
  OP_RET = 0,
  OP_RET_VOID = 1,
  OP_LOAD_IMM = 2,
  OP_LOAD_CONST = 3,
  OP_MOV = 4,

  OP_ADD = 5,
  OP_SUB = 6,
  OP_MUL = 7,
  OP_TDIV = 8,
  OP_MOD = 9,
  OP_AND = 10,
  OP_OR = 11,
  OP_XOR = 12,
  OP_SHL = 13,
  OP_SHR = 14,
  OP_USHR = 15,
  OP_ADD_IMM = 16,
  OP_SUB_IMM = 17,
  OP_MUL_IMM = 18,
  OP_AND_CONST = 19,
  OP_SHR_IMM = 20,
  OP_SHL_IMM = 21,
  OP_INC = 22,
  OP_NEG = 23,
  OP_BIT_NOT = 24,

  OP_JMP = 25,
  OP_JLT = 26,
  OP_JLE = 27,
  OP_JGT = 28,
  OP_JGE = 29,
  OP_JEQ = 30,
  OP_JNE = 31,
  OP_JLT_IMM = 32,
  OP_JLE_IMM = 33,
  OP_JGT_IMM = 34,
  OP_JGE_IMM = 35,
  OP_JEQ_IMM = 36,
  OP_JNE_IMM = 37,
  OP_INC_JLT = 38,
  OP_INC_JLE = 39,
  OP_ADD_REG_JLE = 40,

  OP_NEW_I64_LIST = 41,
  OP_NEW_U8_LIST = 42,
  OP_I64_GET = 43,
  OP_I64_SET = 44,
  OP_U8_GET = 45,
  OP_U8_SET = 46,
  OP_U8_SET_IMM = 47,
  OP_I64_GET_JLT = 48,
  OP_I64_GET_JGT = 49,
  OP_U8_GET_JFALSE = 50,
  OP_U8_GET_JTRUE = 51,

  OP_CALL_SELF_1 = 52,
  OP_CALL_SELF_2 = 53,
  OP_CALL_SELF_3 = 54,
  OP_CALL_SUB_1 = 55,

  // Extended general VM ops (multi-function, objects, vtables, vectors)
  OP_BAILOUT = 56,          // sets vm->error = 1 and aborts to Dart fallback
  OP_CALL_SUB_0 = 57,       // 2-word: regs[a] = sub(w1)(); stride = b
  OP_CALL_SUB_2 = 58,       // 2-word: regs[a] = sub(w1&0xFFFF)(regs[b], regs[c]); stride = w1>>16
  OP_CALL_SUB_3 = 59,       // 2-word: regs[a] = sub(w1&0xFFFF)(regs[b], regs[c], regs[(w1>>16)&0xFF]); stride = w1>>24
  OP_CALL_SUB_N = 60,       // 4-word: a=dst, b=argc, c=stride; w1=target; w2=a0..a3; w3=a4..a7
  OP_NEW_OBJ = 61,          // regs[a] = arena_alloc_obj(classId=b, numFields=c)
  OP_OBJ_GET = 62,          // regs[a] = ((int64_t*)regs[b])[c]
  OP_OBJ_SET = 63,          // ((int64_t*)regs[a])[b] = regs[c]
  OP_CALL_VIRT_0 = 64,      // 2-word: a=dst, b=obj, c=slot; w1=stride
  OP_CALL_VIRT_1 = 65,      // 2-word: a=dst, b=obj, c=arg0; w1=slot|(stride<<16)
  OP_CALL_VIRT_2 = 66,      // 2-word: a=dst, b=obj, c=arg0; w1=arg1|(slot<<8)|(stride<<16)
  OP_VEC_NEW = 67,          // regs[a] = arena_alloc_vec(initCap=b)
  OP_VEC_PUSH = 68,         // vec_push((Vec*)regs[a], regs[b])
  OP_VEC_ADD_ALL = 69,      // vec_add_all((Vec*)regs[a], (Vec*)regs[b])
  OP_VEC_LEN = 70,          // regs[a] = ((Vec*)regs[b])->len
  OP_VEC_GET = 71,          // regs[a] = ((Vec*)regs[b])->data[regs[c]]
  OP_VEC_SET = 72,          // ((Vec*)regs[a])->data[regs[b]] = regs[c]
  OP_NEW_PTR_LIST = 73,     // regs[a] = arena_alloc_i64_zero(regs[b])

  // Fused object-field ops (single dispatch for load-op-store / load-branch)
  OP_OBJ_INC = 74,          // ((int64_t*)regs[a])[b] += (c - 128)
  OP_OBJ_BINOP_IMM = 75,    // 2-word: ((int64_t*)regs[a])[b] op= (int32)w1; c=opkind
  OP_OBJ_BINOP_REG = 76,    // 2-word: ((int64_t*)regs[a])[b] op= regs[w1]; c=opkind
  OP_OBJGET_JEQ_IMM = 77,   // 2-word: if (((int64_t*)regs[a])[b] == c-128) pc = w1
  OP_OBJGET_JNE_IMM = 78,   // 2-word: if (((int64_t*)regs[a])[b] != c-128) pc = w1
  OP_LIST_LEN = 79,         // regs[a] = ((const int64_t*)regs[b])[-1]
  OP_LIST_COPY = 80,        // regs[a] = helper_list_copy(vm, regs[b])
  OP_CLASSID_JEQ = 81,      // 3-word: if (((const int64_t*)regs[a])[-1] == (int32_t)w1) pc = w2
  OP_LIST_SET_LEN = 82,     // ((int64_t*)regs[a])[-1] = regs[b]
  OP_I64_SORT = 83,         // std::sort i64 list regs[a]; b=0 asc, b=1 desc
  OP_I64_SORT_CMP = 84,     // 2-word: std::sort i64 list regs[a] using sub-fn w1; b=stride
  OP_COUNT = 85
};

// Binary-op kinds for OP_OBJ_BINOP_* (index = opkind byte c).
enum BinOpKind : uint8_t {
  BOP_ADD = 0, BOP_SUB = 1, BOP_MUL = 2, BOP_AND = 3, BOP_OR = 4,
  BOP_XOR = 5, BOP_SHL = 6, BOP_SHR = 7, BOP_USHR = 8, BOP_TDIV = 9,
  BOP_MOD = 10
};

static inline int64_t apply_binop(uint32_t kind, int64_t lhs, int64_t rhs) {
  switch (kind) {
    case BOP_ADD: return lhs + rhs;
    case BOP_SUB: return lhs - rhs;
    case BOP_MUL: return lhs * rhs;
    case BOP_AND: return lhs & rhs;
    case BOP_OR: return lhs | rhs;
    case BOP_XOR: return lhs ^ rhs;
    case BOP_SHL: return lhs << rhs;
    case BOP_SHR: return lhs >> rhs;
    case BOP_USHR: return static_cast<int64_t>(static_cast<uint64_t>(lhs) >> rhs);
    case BOP_TDIV: return lhs / rhs;
    default: return lhs % rhs;
  }
}

struct CallFrame {
  const uint32_t* pc;
  int64_t* regs;
  uint8_t ret_reg;
};

struct Vec {
  int64_t* data;
  int64_t len;
  int64_t cap;
};

struct VmState {
  const uint32_t* code_base;
  CallFrame* cs;
  int32_t sp;
  int32_t error;
  uint8_t* arena;
  size_t arena_pos;
  size_t arena_cap;
  const uint32_t* vtable;
  int32_t vtable_stride;
  int32_t _pad;
  void* jit_bailout_rsp;
  void* jit_bailout_rip;
};

static constexpr int32_t kMaxRegs = 32768;
static constexpr int32_t kMaxFrames = 4096;
static constexpr size_t kArenaSize = 16 * 1024 * 1024; // 16 MB bump arena

static thread_local int64_t g_regs[kMaxRegs];
static thread_local CallFrame g_frames[kMaxFrames];
static thread_local uint8_t* g_arena = nullptr;

// Helper allocators shared by interpreter & JIT.
static inline void* arena_alloc_bytes(VmState* vm, size_t bytes) {
  size_t aligned = (vm->arena_pos + 7) & ~size_t(7);
  if (aligned + bytes > vm->arena_cap) {
    vm->error = 1;
    return nullptr;
  }
  void* p = vm->arena + aligned;
  vm->arena_pos = aligned + bytes;
  return p;
}

// i64/pointer lists carry a 1-word header at data[-1] holding the length
// (mirrors the classId header word on objects), enabling OP_LIST_LEN.
static int64_t helper_new_i64_list(VmState* vm, int64_t len, int64_t fill) {
  if (len < 0) {
    vm->error = 1;
    return 0;
  }
  size_t bytes = static_cast<size_t>(len + 1) * sizeof(int64_t);
  auto* raw = static_cast<int64_t*>(arena_alloc_bytes(vm, bytes));
  if (!raw) return 0;
  raw[0] = len;
  int64_t* ptr = raw + 1;
  if (fill == 0) {
    std::memset(ptr, 0, static_cast<size_t>(len) * sizeof(int64_t));
  } else {
    for (int64_t i = 0; i < len; i++) ptr[i] = fill;
  }
  return reinterpret_cast<intptr_t>(ptr);
}

static int64_t helper_list_copy(VmState* vm, int64_t src_addr) {
  const int64_t* src = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(src_addr));
  int64_t len = src[-1];
  if (len < 0) {
    vm->error = 1;
    return 0;
  }
  int64_t dst = helper_new_i64_list(vm, len, 0);
  if (!dst) return 0;
  if (len > 0) {
    std::memcpy(reinterpret_cast<void*>(static_cast<intptr_t>(dst)), src,
                static_cast<size_t>(len) * sizeof(int64_t));
  }
  return dst;
}

static int64_t helper_new_u8_list(VmState* vm, int64_t len, int64_t fill) {
  if (len < 0) {
    vm->error = 1;
    return 0;
  }
  auto* ptr = static_cast<uint8_t*>(arena_alloc_bytes(vm, static_cast<size_t>(len)));
  if (!ptr) return 0;
  std::memset(ptr, static_cast<int>(fill & 0xFF), static_cast<size_t>(len));
  return reinterpret_cast<intptr_t>(ptr);
}

static int64_t helper_new_obj(VmState* vm, int64_t class_id, int64_t num_fields) {
  size_t bytes = static_cast<size_t>(num_fields + 1) * sizeof(int64_t);
  auto* ptr = static_cast<int64_t*>(arena_alloc_bytes(vm, bytes));
  if (!ptr) return 0;
  std::memset(ptr, 0, bytes);
  ptr[0] = class_id;
  return reinterpret_cast<intptr_t>(ptr + 1);
}

static int64_t helper_vec_new(VmState* vm, int64_t init_cap) {
  if (init_cap < 4) init_cap = 4;
  auto* v = static_cast<Vec*>(arena_alloc_bytes(vm, sizeof(Vec)));
  if (!v) return 0;
  auto* data = static_cast<int64_t*>(
      arena_alloc_bytes(vm, static_cast<size_t>(init_cap) * sizeof(int64_t)));
  if (!data) return 0;
  v->data = data;
  v->len = 0;
  v->cap = init_cap;
  return reinterpret_cast<intptr_t>(v);
}

static void helper_vec_push(VmState* vm, int64_t vec_addr, int64_t val) {
  auto* v = reinterpret_cast<Vec*>(static_cast<intptr_t>(vec_addr));
  if (v->len == v->cap) {
    int64_t new_cap = v->cap * 2;
    auto* nd = static_cast<int64_t*>(
        arena_alloc_bytes(vm, static_cast<size_t>(new_cap) * sizeof(int64_t)));
    if (!nd) return;
    std::memcpy(nd, v->data, static_cast<size_t>(v->len) * sizeof(int64_t));
    v->data = nd;
    v->cap = new_cap;
  }
  v->data[v->len++] = val;
}

static void helper_vec_add_all(VmState* vm, int64_t dst_addr, int64_t src_addr) {
  auto* d = reinterpret_cast<Vec*>(static_cast<intptr_t>(dst_addr));
  auto* s = reinterpret_cast<Vec*>(static_cast<intptr_t>(src_addr));
  if (s->len == 0) return;
  int64_t need = d->len + s->len;
  if (need > d->cap) {
    int64_t new_cap = d->cap;
    while (new_cap < need) new_cap *= 2;
    auto* nd = static_cast<int64_t*>(
        arena_alloc_bytes(vm, static_cast<size_t>(new_cap) * sizeof(int64_t)));
    if (!nd) return;
    if (d->len > 0) {
      std::memcpy(nd, d->data, static_cast<size_t>(d->len) * sizeof(int64_t));
    }
    d->data = nd;
    d->cap = new_cap;
  }
  std::memcpy(d->data + d->len, s->data, static_cast<size_t>(s->len) * sizeof(int64_t));
  d->len = need;
}

static void helper_i64_sort(int64_t list_addr, int64_t desc) {
  auto* ptr = reinterpret_cast<int64_t*>(static_cast<intptr_t>(list_addr));
  int64_t len = ptr[-1];
  if (len <= 1) return;
  if (desc) {
    std::sort(ptr, ptr + len, [](int64_t a, int64_t b) { return a > b; });
  } else {
    std::sort(ptr, ptr + len);
  }
}

// ============================================================================
// 1. App-Store-Safe `[[clang::musttail]]` Threaded Interpreter
// ============================================================================

typedef int64_t (*Handler)(
    uint32_t ins,
    const uint32_t* pc,
    int64_t* regs,
    const int64_t* consts,
    VmState* vm,
    const void* dispatch) PRESERVE_NONE;

extern const Handler kDispatch[OP_COUNT];

#define DISPATCH_NEXT()                                                   \
  do {                                                                    \
    uint32_t next = *pc++;                                                \
    const Handler* tbl = static_cast<const Handler*>(dispatch);           \
    MUSTTAIL return tbl[next & 0xFF](next, pc, regs, consts, vm, dispatch); \
  } while (0)

#define OP_FN(name)                                                       \
  PRESERVE_NONE static int64_t name(                                      \
      uint32_t ins,                                                       \
      const uint32_t* pc,                                                 \
      int64_t* regs,                                                      \
      const int64_t* consts,                                              \
      VmState* vm,                                                        \
      const void* dispatch)

OP_FN(op_ret) {
  int64_t val = regs[(ins >> 8) & 0xFF];
  if (vm->sp == 0) return val;
  CallFrame f = vm->cs[--vm->sp];
  regs = f.regs;
  pc = f.pc;
  if (f.ret_reg != 255) regs[f.ret_reg] = val;
  DISPATCH_NEXT();
}

OP_FN(op_ret_void) {
  (void)ins;
  if (vm->sp == 0) return 0;
  CallFrame f = vm->cs[--vm->sp];
  regs = f.regs;
  pc = f.pc;
  DISPATCH_NEXT();
}

OP_FN(op_load_imm) {
  regs[(ins >> 8) & 0xFF] = static_cast<int64_t>(ins >> 16) - 32768;
  DISPATCH_NEXT();
}

OP_FN(op_load_const) {
  regs[(ins >> 8) & 0xFF] = consts[ins >> 16];
  DISPATCH_NEXT();
}

OP_FN(op_mov) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF];
  DISPATCH_NEXT();
}

OP_FN(op_add) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] + regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_sub) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] - regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_mul) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] * regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_tdiv) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] / regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_mod) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] % regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_and) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] & regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_or) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] | regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_xor) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] ^ regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_shl) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] << regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_shr) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] >> regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_ushr) {
  regs[(ins >> 8) & 0xFF] = static_cast<int64_t>(
      static_cast<uint64_t>(regs[(ins >> 16) & 0xFF]) >> regs[ins >> 24]);
  DISPATCH_NEXT();
}

OP_FN(op_add_imm) {
  regs[(ins >> 8) & 0xFF] =
      regs[(ins >> 16) & 0xFF] + (static_cast<int64_t>(ins >> 24) - 128);
  DISPATCH_NEXT();
}

OP_FN(op_sub_imm) {
  regs[(ins >> 8) & 0xFF] =
      regs[(ins >> 16) & 0xFF] - (static_cast<int64_t>(ins >> 24) - 128);
  DISPATCH_NEXT();
}

OP_FN(op_mul_imm) {
  regs[(ins >> 8) & 0xFF] =
      regs[(ins >> 16) & 0xFF] * (static_cast<int64_t>(ins >> 24) - 128);
  DISPATCH_NEXT();
}

OP_FN(op_and_const) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] & consts[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_shr_imm) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] >> (ins >> 24);
  DISPATCH_NEXT();
}

OP_FN(op_shl_imm) {
  regs[(ins >> 8) & 0xFF] = regs[(ins >> 16) & 0xFF] << (ins >> 24);
  DISPATCH_NEXT();
}

OP_FN(op_inc) {
  regs[(ins >> 8) & 0xFF] += static_cast<int64_t>(ins >> 16) - 32768;
  DISPATCH_NEXT();
}

OP_FN(op_neg) {
  regs[(ins >> 8) & 0xFF] = -regs[(ins >> 16) & 0xFF];
  DISPATCH_NEXT();
}

OP_FN(op_bit_not) {
  regs[(ins >> 8) & 0xFF] = ~regs[(ins >> 16) & 0xFF];
  DISPATCH_NEXT();
}

OP_FN(op_jmp) {
  pc = vm->code_base + (ins >> 16);
  DISPATCH_NEXT();
}

OP_FN(op_jlt) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] < regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jle) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] <= regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jgt) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] > regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jge) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] >= regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jeq) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] == regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jne) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] != regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jlt_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] < static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jle_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] <= static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jgt_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] > static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jge_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] >= static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jeq_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] == static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_jne_imm) {
  uint32_t target = *pc++;
  if (regs[(ins >> 8) & 0xFF] != static_cast<int64_t>((ins >> 16) & 0xFF) - 128)
    pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_inc_jlt) {
  uint32_t target = *pc++;
  int64_t v = regs[(ins >> 8) & 0xFF] + (static_cast<int64_t>(ins >> 24) - 128);
  regs[(ins >> 8) & 0xFF] = v;
  if (v < regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_inc_jle) {
  uint32_t target = *pc++;
  int64_t v = regs[(ins >> 8) & 0xFF] + (static_cast<int64_t>(ins >> 24) - 128);
  regs[(ins >> 8) & 0xFF] = v;
  if (v <= regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_add_reg_jle) {
  uint32_t target = *pc++;
  int64_t v = regs[(ins >> 8) & 0xFF] + regs[ins >> 24];
  regs[(ins >> 8) & 0xFF] = v;
  if (v <= regs[(ins >> 16) & 0xFF]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_new_i64_list) {
  int64_t p = helper_new_i64_list(vm, regs[(ins >> 16) & 0xFF], regs[ins >> 24]);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_new_u8_list) {
  int64_t p = helper_new_u8_list(vm, regs[(ins >> 16) & 0xFF], ins >> 24);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_i64_get) {
  auto* arr = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = arr[regs[ins >> 24]];
  DISPATCH_NEXT();
}

OP_FN(op_i64_set) {
  auto* arr = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  arr[regs[(ins >> 16) & 0xFF]] = regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_u8_get) {
  auto* arr = reinterpret_cast<const uint8_t*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = arr[regs[ins >> 24]];
  DISPATCH_NEXT();
}

OP_FN(op_u8_set) {
  auto* arr = reinterpret_cast<uint8_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  arr[regs[(ins >> 16) & 0xFF]] = static_cast<uint8_t>(regs[ins >> 24]);
  DISPATCH_NEXT();
}

OP_FN(op_u8_set_imm) {
  auto* arr = reinterpret_cast<uint8_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  arr[regs[(ins >> 16) & 0xFF]] = static_cast<uint8_t>(ins >> 24);
  DISPATCH_NEXT();
}

OP_FN(op_i64_get_jlt) {
  uint32_t target = *pc++;
  auto* arr = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (arr[regs[(ins >> 16) & 0xFF]] < regs[ins >> 24]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_i64_get_jgt) {
  uint32_t target = *pc++;
  auto* arr = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (arr[regs[(ins >> 16) & 0xFF]] > regs[ins >> 24]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_u8_get_jfalse) {
  uint32_t target = *pc++;
  auto* arr = reinterpret_cast<const uint8_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (!arr[regs[(ins >> 16) & 0xFF]]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_u8_get_jtrue) {
  uint32_t target = *pc++;
  auto* arr = reinterpret_cast<const uint8_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (arr[regs[(ins >> 16) & 0xFF]]) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_call_self_1) {
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (ins >> 24);
  regs[0] = a0;
  pc = vm->code_base;
  DISPATCH_NEXT();
}

OP_FN(op_call_self_2) {
  uint32_t stride = *pc++;
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  int64_t a1 = regs[ins >> 24];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += stride;
  regs[0] = a0;
  regs[1] = a1;
  pc = vm->code_base;
  DISPATCH_NEXT();
}

OP_FN(op_call_self_3) {
  uint32_t w1 = *pc++;
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  int64_t a1 = regs[ins >> 24];
  int64_t a2 = regs[w1 & 0xFF];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (w1 >> 8);
  regs[0] = a0;
  regs[1] = a1;
  regs[2] = a2;
  pc = vm->code_base;
  DISPATCH_NEXT();
}

OP_FN(op_call_sub_1) {
  uint32_t target = *pc++;
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (ins >> 24);
  regs[0] = a0;
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_bailout) {
  (void)ins; (void)pc; (void)regs; (void)consts; (void)dispatch;
  vm->error = 1;
  return 0;
}

OP_FN(op_call_sub_0) {
  uint32_t target = *pc++;
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += ((ins >> 16) & 0xFF);
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_call_sub_2) {
  uint32_t w1 = *pc++;
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  int64_t a1 = regs[ins >> 24];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (w1 >> 16);
  regs[0] = a0;
  regs[1] = a1;
  pc = vm->code_base + (w1 & 0xFFFF);
  DISPATCH_NEXT();
}

OP_FN(op_call_sub_3) {
  uint32_t w1 = *pc++;
  int64_t a0 = regs[(ins >> 16) & 0xFF];
  int64_t a1 = regs[ins >> 24];
  int64_t a2 = regs[(w1 >> 16) & 0xFF];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (w1 >> 24);
  regs[0] = a0;
  regs[1] = a1;
  regs[2] = a2;
  pc = vm->code_base + (w1 & 0xFFFF);
  DISPATCH_NEXT();
}

OP_FN(op_call_sub_n) {
  uint32_t target = *pc++;
  uint32_t w2 = *pc++;
  uint32_t w3 = *pc++;
  uint32_t argc = (ins >> 16) & 0xFF;
  int64_t tmp[8];
  for (uint32_t i = 0; i < argc && i < 4; i++) {
    tmp[i] = regs[(w2 >> (i * 8)) & 0xFF];
  }
  for (uint32_t i = 4; i < argc && i < 8; i++) {
    tmp[i] = regs[(w3 >> ((i - 4) * 8)) & 0xFF];
  }
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (ins >> 24);
  for (uint32_t i = 0; i < argc && i < 8; i++) regs[i] = tmp[i];
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_new_obj) {
  int64_t p = helper_new_obj(vm, (ins >> 16) & 0xFF, ins >> 24);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_obj_get) {
  auto* obj = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = obj[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_obj_set) {
  auto* obj = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  obj[(ins >> 16) & 0xFF] = regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_call_virt_0) {
  uint32_t stride = *pc++;
  int64_t obj = regs[(ins >> 16) & 0xFF];
  int64_t class_id = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(obj))[-1];
  uint32_t target = vm->vtable[class_id * vm->vtable_stride + (ins >> 24)];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += stride;
  regs[0] = obj;
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_call_virt_1) {
  uint32_t w1 = *pc++;
  int64_t obj = regs[(ins >> 16) & 0xFF];
  int64_t a0 = regs[ins >> 24];
  int64_t class_id = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(obj))[-1];
  uint32_t target = vm->vtable[class_id * vm->vtable_stride + (w1 & 0xFFFF)];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (w1 >> 16);
  regs[0] = obj;
  regs[1] = a0;
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_call_virt_2) {
  uint32_t w1 = *pc++;
  int64_t obj = regs[(ins >> 16) & 0xFF];
  int64_t a0 = regs[ins >> 24];
  int64_t a1 = regs[w1 & 0xFF];
  int64_t class_id = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(obj))[-1];
  uint32_t target = vm->vtable[class_id * vm->vtable_stride + ((w1 >> 8) & 0xFF)];
  vm->cs[vm->sp++] = {pc, regs, static_cast<uint8_t>((ins >> 8) & 0xFF)};
  regs += (w1 >> 16);
  regs[0] = obj;
  regs[1] = a0;
  regs[2] = a1;
  pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_vec_new) {
  int64_t p = helper_vec_new(vm, (ins >> 16) & 0xFF);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_vec_push) {
  helper_vec_push(vm, regs[(ins >> 8) & 0xFF], regs[(ins >> 16) & 0xFF]);
  if (vm->error) return 0;
  DISPATCH_NEXT();
}

OP_FN(op_vec_add_all) {
  helper_vec_add_all(vm, regs[(ins >> 8) & 0xFF], regs[(ins >> 16) & 0xFF]);
  if (vm->error) return 0;
  DISPATCH_NEXT();
}

OP_FN(op_vec_len) {
  auto* v = reinterpret_cast<const Vec*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = v->len;
  DISPATCH_NEXT();
}

OP_FN(op_vec_get) {
  auto* v = reinterpret_cast<const Vec*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = v->data[regs[ins >> 24]];
  DISPATCH_NEXT();
}

OP_FN(op_vec_set) {
  auto* v = reinterpret_cast<Vec*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  v->data[regs[(ins >> 16) & 0xFF]] = regs[ins >> 24];
  DISPATCH_NEXT();
}

OP_FN(op_new_ptr_list) {
  int64_t p = helper_new_i64_list(vm, regs[(ins >> 16) & 0xFF], 0);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_obj_inc) {
  auto* obj = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  obj[(ins >> 16) & 0xFF] += static_cast<int64_t>(ins >> 24) - 128;
  DISPATCH_NEXT();
}

OP_FN(op_obj_binop_imm) {
  uint32_t imm32 = *pc++;
  auto* obj = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  int64_t& slot = obj[(ins >> 16) & 0xFF];
  slot = apply_binop(ins >> 24, slot, static_cast<int32_t>(imm32));
  DISPATCH_NEXT();
}

OP_FN(op_obj_binop_reg) {
  uint32_t src = *pc++;
  auto* obj = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  int64_t& slot = obj[(ins >> 16) & 0xFF];
  slot = apply_binop(ins >> 24, slot, regs[src]);
  DISPATCH_NEXT();
}

OP_FN(op_objget_jeq_imm) {
  uint32_t target = *pc++;
  auto* obj = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (obj[(ins >> 16) & 0xFF] == static_cast<int64_t>(ins >> 24) - 128) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_objget_jne_imm) {
  uint32_t target = *pc++;
  auto* obj = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (obj[(ins >> 16) & 0xFF] != static_cast<int64_t>(ins >> 24) - 128) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_list_len) {
  auto* arr = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 16) & 0xFF]));
  regs[(ins >> 8) & 0xFF] = arr[-1];
  DISPATCH_NEXT();
}

OP_FN(op_list_copy) {
  int64_t p = helper_list_copy(vm, regs[(ins >> 16) & 0xFF]);
  if (vm->error) return 0;
  regs[(ins >> 8) & 0xFF] = p;
  DISPATCH_NEXT();
}

OP_FN(op_classid_jeq) {
  uint32_t class_id = *pc++;
  uint32_t target = *pc++;
  auto* obj = reinterpret_cast<const int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  if (obj[-1] == static_cast<int32_t>(class_id)) pc = vm->code_base + target;
  DISPATCH_NEXT();
}

OP_FN(op_list_set_len) {
  auto* arr = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  arr[-1] = regs[(ins >> 16) & 0xFF];
  DISPATCH_NEXT();
}

OP_FN(op_i64_sort) {
  helper_i64_sort(regs[(ins >> 8) & 0xFF], (ins >> 16) & 0xFF);
  DISPATCH_NEXT();
}

OP_FN(op_i64_sort_cmp) {
  uint32_t target = *pc++;
  auto* ptr = reinterpret_cast<int64_t*>(static_cast<intptr_t>(regs[(ins >> 8) & 0xFF]));
  int64_t len = ptr[-1];
  if (len > 1) {
    uint32_t stride = (ins >> 16) & 0xFF;
    int64_t* callee_regs = regs + stride;
    const uint32_t* entry_pc = vm->code_base + target;
    int32_t saved_sp = vm->sp;
    vm->cs += saved_sp;
    vm->sp = 0;
    std::sort(ptr, ptr + len, [&](int64_t x, int64_t y) {
      if (vm->error) return false;
      callee_regs[0] = x;
      callee_regs[1] = y;
      const uint32_t* cpc = entry_pc;
      uint32_t cins = *cpc++;
      return kDispatch[cins & 0xFF](cins, cpc, callee_regs, consts, vm, kDispatch) < 0;
    });
    vm->cs -= saved_sp;
    vm->sp = saved_sp;
    if (vm->error) return 0;
  }
  DISPATCH_NEXT();
}

const Handler kDispatch[OP_COUNT] = {
    op_ret,           op_ret_void,      op_load_imm,     op_load_const,
    op_mov,           op_add,           op_sub,          op_mul,
    op_tdiv,          op_mod,           op_and,          op_or,
    op_xor,           op_shl,           op_shr,          op_ushr,
    op_add_imm,       op_sub_imm,       op_mul_imm,      op_and_const,
    op_shr_imm,       op_shl_imm,       op_inc,          op_neg,
    op_bit_not,       op_jmp,           op_jlt,          op_jle,
    op_jgt,           op_jge,           op_jeq,          op_jne,
    op_jlt_imm,       op_jle_imm,       op_jgt_imm,      op_jge_imm,
    op_jeq_imm,       op_jne_imm,       op_inc_jlt,      op_inc_jle,
    op_add_reg_jle,   op_new_i64_list,  op_new_u8_list,  op_i64_get,
    op_i64_set,       op_u8_get,        op_u8_set,       op_u8_set_imm,
    op_i64_get_jlt,   op_i64_get_jgt,   op_u8_get_jfalse, op_u8_get_jtrue,
    op_call_self_1,   op_call_self_2,   op_call_self_3,  op_call_sub_1,
    op_bailout,       op_call_sub_0,    op_call_sub_2,   op_call_sub_3,
    op_call_sub_n,    op_new_obj,       op_obj_get,      op_obj_set,
    op_call_virt_0,   op_call_virt_1,   op_call_virt_2,  op_vec_new,
    op_vec_push,      op_vec_add_all,   op_vec_len,      op_vec_get,
    op_vec_set,       op_new_ptr_list,  op_obj_inc,      op_obj_binop_imm,
    op_obj_binop_reg, op_objget_jeq_imm, op_objget_jne_imm,
    op_list_len,      op_list_copy,     op_classid_jeq,
    op_list_set_len,  op_i64_sort,      op_i64_sort_cmp,
};

// ============================================================================
// 2. Optional Baseline JIT Compiler (x86-64 & ARM64 / AArch64)
// ============================================================================
#if D4RT_HAS_X64_JIT || D4RT_HAS_ARM64_JIT

using JitEntryFn = int64_t (*)(int64_t* regs, const int64_t* consts, VmState* vm, void** jit_vtable);

static void helper_i64_sort_cmp_jit(
    VmState* vm,
    int64_t list_addr,
    int64_t* callee_regs,
    const int64_t* consts,
    void** jit_vtable,
    JitEntryFn cmp_fn) {
  auto* ptr = reinterpret_cast<int64_t*>(static_cast<intptr_t>(list_addr));
  int64_t len = ptr[-1];
  if (len <= 1) return;
  std::sort(ptr, ptr + len, [&](int64_t x, int64_t y) {
    if (vm->error) return false;
    callee_regs[0] = x;
    callee_regs[1] = y;
    return cmp_fn(callee_regs, consts, vm, jit_vtable) < 0;
  });
}

struct JitCacheEntry {
  std::atomic<int> state{0}; // 0=empty, 1=ready, 2=failed
  const uint32_t* code_key = nullptr;
  JitEntryFn fn = nullptr;
  void** jit_vtable = nullptr;
  size_t mmap_size = 0;
  bool failed = false;
};

static constexpr size_t kJitCacheSize = 256;
static JitCacheEntry g_jit_cache[kJitCacheSize];
static std::mutex g_jit_mutex;
static int g_jit_enabled = -1; // -1 = uninit, 0 = disabled, 1 = enabled

static bool is_jit_enabled() {
  if (g_jit_enabled < 0) {
    const char* env = std::getenv("D4RT_VM_NO_JIT");
    g_jit_enabled = (env && env[0] != '\0' && env[0] != '0') ? 0 : 1;
  }
  return g_jit_enabled == 1;
}

#if D4RT_HAS_X64_JIT
// Pinned registers inside x86-64 JIT code:
//   rbx = int64_t* regs (current frame base)
//   r12 = const int64_t* consts
//   r13 = VmState* vm
//   r14 = void** jit_vtable (optional, for OP_CALL_VIRT_*)
class X64Emitter {
 public:
  std::vector<uint8_t> buf;

  static constexpr uint8_t RAX = 0, RCX = 1, RDX = 2, RBX = 3, RSP = 4, RSI = 6, RDI = 7;
  static constexpr uint8_t R8 = 8, R9 = 9, R10 = 10, R11 = 11, R12 = 12, R13 = 13, R14 = 14, R15 = 15;

  // Guest-register cache: cacheVm_[hostReg] = guest slot whose current value
  // the host register provably holds AND that memory already holds (clean
  // invariant), or -1. Any direct write to a pooled host register must call
  // cache_invalidate() first; the cache is flushed at branch targets,
  // calls, and returns. R10/R11 are otherwise unused by the emitter.
  int cacheVm_[16];
  X64Emitter() {
    for (int i = 0; i < 16; i++) cacheVm_[i] = -1;
  }
  static bool is_pooled(uint8_t r) {
    return r == RAX || r == RCX || r == R8 || r == R9 || r == R10 || r == R11;
  }
  void cache_invalidate(uint8_t r) {
    if (is_pooled(r)) cacheVm_[r] = -1;
  }
  void cache_flush_all() {
    cacheVm_[RAX] = cacheVm_[RCX] = cacheVm_[R8] = -1;
    cacheVm_[R9] = cacheVm_[R10] = cacheVm_[R11] = -1;
  }

  void b(uint8_t v) { buf.push_back(v); }
  void u32(uint32_t v) {
    b(v & 0xFF); b((v >> 8) & 0xFF); b((v >> 16) & 0xFF); b((v >> 24) & 0xFF);
  }
  void u64(uint64_t v) {
    u32(static_cast<uint32_t>(v));
    u32(static_cast<uint32_t>(v >> 32));
  }
  void patch_i32(size_t pos, int32_t v) {
    uint32_t u = static_cast<uint32_t>(v);
    buf[pos] = u & 0xFF; buf[pos + 1] = (u >> 8) & 0xFF;
    buf[pos + 2] = (u >> 16) & 0xFF; buf[pos + 3] = (u >> 24) & 0xFF;
  }

  void rex(bool w, uint8_t r, uint8_t x, uint8_t rm) {
    uint8_t v = 0x40 | (w ? 8 : 0) | ((r & 8) ? 4 : 0) | ((x & 8) ? 2 : 0) | ((rm & 8) ? 1 : 0);
    if (v != 0x40) b(v);
  }
  void rex_w(uint8_t r, uint8_t rm) { rex(true, r, 0, rm); }

  void modrm_disp(uint8_t reg, uint8_t base, int32_t disp) {
    uint8_t r = reg & 7, rm = base & 7;
    if (disp == 0 && rm != 5) {
      b(static_cast<uint8_t>((r << 3) | rm));
      if (rm == 4) b(0x24);
    } else if (disp >= -128 && disp <= 127) {
      b(static_cast<uint8_t>(0x40 | (r << 3) | rm));
      if (rm == 4) b(0x24);
      b(static_cast<uint8_t>(disp));
    } else {
      b(static_cast<uint8_t>(0x80 | (r << 3) | rm));
      if (rm == 4) b(0x24);
      u32(static_cast<uint32_t>(disp));
    }
  }

  // mov dst, [rbx + vm_reg*8] (cache-aware for pooled dst)
  void load_r(uint8_t dst, uint32_t vm_reg) {
    if (is_pooled(dst)) {
      if (cacheVm_[dst] == static_cast<int>(vm_reg)) return;  // hit: already there
      cacheVm_[dst] = -1;
      static constexpr uint8_t kPool[6] = {RAX, RCX, R8, R9, R10, R11};
      for (uint8_t h : kPool) {
        if (h != dst && cacheVm_[h] == static_cast<int>(vm_reg)) {
          mov_r_r(dst, h);
          cacheVm_[dst] = static_cast<int>(vm_reg);
          return;
        }
      }
    }
    rex_w(dst, RBX); b(0x8B); modrm_disp(dst, RBX, static_cast<int32_t>(vm_reg * 8));
    if (is_pooled(dst)) cacheVm_[dst] = static_cast<int>(vm_reg);
  }
  // mov [rbx + vm_reg*8], src (cache-aware for pooled src)
  void store_r(uint32_t vm_reg, uint8_t src) {
    if (is_pooled(src) && cacheVm_[src] == static_cast<int>(vm_reg)) return;  // already stored
    static constexpr uint8_t kPool[6] = {RAX, RCX, R8, R9, R10, R11};
    for (uint8_t h : kPool) {
      if (h != src && cacheVm_[h] == static_cast<int>(vm_reg)) cacheVm_[h] = -1;
    }
    rex_w(src, RBX); b(0x89); modrm_disp(src, RBX, static_cast<int32_t>(vm_reg * 8));
    if (is_pooled(src)) cacheVm_[src] = static_cast<int>(vm_reg);
  }
  // lea dst, [base + disp]
  void lea_r_disp(uint8_t dst, uint8_t base, int32_t disp) {
    cache_invalidate(dst);
    rex_w(dst, base); b(0x8D); modrm_disp(dst, base, disp);
  }
  // lea dst, [rip + rel32]; returns patch_pos for rel32
  size_t lea_rip_rel32(uint8_t dst) {
    cache_invalidate(dst);
    rex_w(dst, 0); b(0x8D); b(static_cast<uint8_t>(((dst & 7) << 3) | 5));
    size_t p = buf.size();
    u32(0);
    return p;
  }
  // mov dst, [base + disp]
  void mov_r_m64(uint8_t dst, uint8_t base, int32_t disp) {
    cache_invalidate(dst);
    rex_w(dst, base); b(0x8B); modrm_disp(dst, base, disp);
  }
  // mov [base + disp], src
  void mov_m64_r(uint8_t base, int32_t disp, uint8_t src) {
    rex_w(src, base); b(0x89); modrm_disp(src, base, disp);
  }
  // mov dst, [base + idx*8]
  void mov_r_m64_idx8(uint8_t dst, uint8_t base, uint8_t idx) {
    cache_invalidate(dst);
    rex(true, dst, idx, base);
    b(0x8B);
    uint8_t r = dst & 7, rm = base & 7, ix = idx & 7;
    if (rm == 5) {
      b(static_cast<uint8_t>(0x40 | (r << 3) | 4));
      b(static_cast<uint8_t>((3 << 6) | (ix << 3) | rm));
      b(0);
    } else {
      b(static_cast<uint8_t>((r << 3) | 4));
      b(static_cast<uint8_t>((3 << 6) | (ix << 3) | rm));
    }
  }
  // mov [base + idx*8], src
  void mov_m64_idx8_r(uint8_t base, uint8_t idx, uint8_t src) {
    rex(true, src, idx, base);
    b(0x89);
    uint8_t r = src & 7, rm = base & 7, ix = idx & 7;
    if (rm == 5) {
      b(static_cast<uint8_t>(0x40 | (r << 3) | 4));
      b(static_cast<uint8_t>((3 << 6) | (ix << 3) | rm));
      b(0);
    } else {
      b(static_cast<uint8_t>((r << 3) | 4));
      b(static_cast<uint8_t>((3 << 6) | (ix << 3) | rm));
    }
  }
  // movzx dst, byte [base + idx]
  void movzx_r_m8_idx(uint8_t dst, uint8_t base, uint8_t idx) {
    cache_invalidate(dst);
    rex(true, dst, idx, base);
    b(0x0F); b(0xB6);
    uint8_t r = dst & 7, rm = base & 7, ix = idx & 7;
    if (rm == 5) {
      b(static_cast<uint8_t>(0x40 | (r << 3) | 4));
      b(static_cast<uint8_t>((ix << 3) | rm));
      b(0);
    } else {
      b(static_cast<uint8_t>((r << 3) | 4));
      b(static_cast<uint8_t>((ix << 3) | rm));
    }
  }
  // mov byte [base + idx], src (src must be RAX/RCX/RDX/RSI/RDI/R8..R11)
  void mov_m8_idx_r(uint8_t base, uint8_t idx, uint8_t src) {
    rex(false, src, idx, base);
    if (src >= 4 && src <= 7 && (base < 8 && idx < 8)) b(0x40); // REX for sil/dil
    b(0x88);
    uint8_t r = src & 7, rm = base & 7, ix = idx & 7;
    if (rm == 5) {
      b(static_cast<uint8_t>(0x40 | (r << 3) | 4));
      b(static_cast<uint8_t>((ix << 3) | rm));
      b(0);
    } else {
      b(static_cast<uint8_t>((r << 3) | 4));
      b(static_cast<uint8_t>((ix << 3) | rm));
    }
  }
  // mov byte [base + idx], imm8
  void mov_m8_idx_imm(uint8_t base, uint8_t idx, uint8_t imm) {
    rex(false, 0, idx, base);
    b(0xC6);
    uint8_t rm = base & 7, ix = idx & 7;
    if (rm == 5) {
      b(0x44); b(static_cast<uint8_t>((ix << 3) | rm)); b(0);
    } else {
      b(0x04); b(static_cast<uint8_t>((ix << 3) | rm));
    }
    b(imm);
  }
  void mov_r_r(uint8_t dst, uint8_t src) {
    cache_invalidate(dst);
    rex_w(src, dst); b(0x89); b(static_cast<uint8_t>(0xC0 | ((src & 7) << 3) | (dst & 7)));
  }
  void mov_r_imm64(uint8_t dst, int64_t imm) {
    cache_invalidate(dst);
    if (imm >= INT32_MIN && imm <= INT32_MAX) {
      rex_w(0, dst); b(0xC7); b(static_cast<uint8_t>(0xC0 | (dst & 7)));
      u32(static_cast<uint32_t>(static_cast<int32_t>(imm)));
    } else {
      rex_w(0, dst); b(static_cast<uint8_t>(0xB8 | (dst & 7)));
      u64(static_cast<uint64_t>(imm));
    }
  }
  void add_r_imm32(uint8_t dst, int32_t imm) {
    if (imm == 0) return;
    cache_invalidate(dst);
    rex_w(0, dst);
    if (imm >= -128 && imm <= 127) {
      b(0x83); b(static_cast<uint8_t>(0xC0 | (dst & 7))); b(static_cast<uint8_t>(imm));
    } else {
      b(0x81); b(static_cast<uint8_t>(0xC0 | (dst & 7))); u32(static_cast<uint32_t>(imm));
    }
  }
  void sub_r_imm32(uint8_t dst, int32_t imm) {
    if (imm == 0) return;
    cache_invalidate(dst);
    rex_w(0, dst);
    if (imm >= -128 && imm <= 127) {
      b(0x83); b(static_cast<uint8_t>(0xE8 | (dst & 7))); b(static_cast<uint8_t>(imm));
    } else {
      b(0x81); b(static_cast<uint8_t>(0xE8 | (dst & 7))); u32(static_cast<uint32_t>(imm));
    }
  }
  void alu_r_r(uint8_t op, uint8_t dst, uint8_t src) {
    cache_invalidate(dst);
    rex_w(src, dst); b(op); b(static_cast<uint8_t>(0xC0 | ((src & 7) << 3) | (dst & 7)));
  }
  // ALU r64, imm32 (ext: ADD=0 OR=1 AND=4 SUB=5 XOR=6)
  void alu_r_imm32(uint8_t ext, uint8_t dst, int32_t imm) {
    cache_invalidate(dst);
    rex_w(0, dst);
    b(0x81); b(static_cast<uint8_t>(0xC0 | ((ext & 7) << 3) | (dst & 7)));
    u32(static_cast<uint32_t>(imm));
  }
  void imul_r_r(uint8_t dst, uint8_t src) {
    cache_invalidate(dst);
    rex_w(dst, src); b(0x0F); b(0xAF); b(static_cast<uint8_t>(0xC0 | ((dst & 7) << 3) | (src & 7)));
  }
  void imul_r_r_imm32(uint8_t dst, uint8_t src, int32_t imm) {
    cache_invalidate(dst);
    rex_w(dst, src);
    if (imm >= -128 && imm <= 127) {
      b(0x6B); b(static_cast<uint8_t>(0xC0 | ((dst & 7) << 3) | (src & 7)));
      b(static_cast<uint8_t>(imm));
    } else {
      b(0x69); b(static_cast<uint8_t>(0xC0 | ((dst & 7) << 3) | (src & 7)));
      u32(static_cast<uint32_t>(imm));
    }
  }
  void cmp_r_r(uint8_t a, uint8_t breg) {
    rex_w(breg, a); b(0x39); b(static_cast<uint8_t>(0xC0 | ((breg & 7) << 3) | (a & 7)));
  }
  void cmp_r_imm32(uint8_t a, int32_t imm) {
    rex_w(0, a);
    if (imm >= -128 && imm <= 127) {
      b(0x83); b(static_cast<uint8_t>(0xF8 | (a & 7))); b(static_cast<uint8_t>(imm));
    } else {
      b(0x81); b(static_cast<uint8_t>(0xF8 | (a & 7))); u32(static_cast<uint32_t>(imm));
    }
  }
  void push_r(uint8_t r) { if (r >= 8) b(0x41); b(static_cast<uint8_t>(0x50 | (r & 7))); }
  void pop_r(uint8_t r) { cache_invalidate(r); if (r >= 8) b(0x41); b(static_cast<uint8_t>(0x58 | (r & 7))); }

  size_t jmp_rel32() { b(0xE9); size_t p = buf.size(); u32(0); return p; }
  size_t jcc_rel32(uint8_t cc) { b(0x0F); b(cc); size_t p = buf.size(); u32(0); return p; }
  size_t call_rel32() { cache_flush_all(); b(0xE8); size_t p = buf.size(); u32(0); return p; }
  void call_abs(void* fn) {
    cache_flush_all();
    mov_r_imm64(RAX, reinterpret_cast<intptr_t>(fn));
    b(0xFF); b(0xD0); // call rax
  }
  void ret() { b(0xC3); }
};

struct Reloc {
  size_t patch_pos;
  uint32_t target_bc_pc;
};

struct CmpStubReloc {
  size_t lea_patch_pos;
  uint32_t target_bc_pc;
};

static JitCacheEntry* jit_compile_or_get(
    const uint32_t* code,
    int32_t code_len,
    const uint32_t* vtable,
    int32_t vtable_stride,
    int32_t vtable_len) {
  size_t slot = (reinterpret_cast<uintptr_t>(code) >> 4) & (kJitCacheSize - 1);
  // Lock-free fast-path lookup.
  for (size_t probe = 0; probe < 16; probe++) {
    JitCacheEntry& e = g_jit_cache[(slot + probe) & (kJitCacheSize - 1)];
    int st = e.state.load(std::memory_order_acquire);
    if (st == 0) break;
    if (e.code_key == code) return &e;
  }

  std::lock_guard<std::mutex> lock(g_jit_mutex);
  for (size_t probe = 0; probe < 16; probe++) {
    JitCacheEntry& e = g_jit_cache[(slot + probe) & (kJitCacheSize - 1)];
    int st = e.state.load(std::memory_order_relaxed);
    if (st != 0) {
      if (e.code_key == code) return &e;
      continue;
    }
    e.code_key = code;
    e.failed = true;

    X64Emitter em;
    std::vector<size_t> pc_to_off(static_cast<size_t>(code_len) + 1, 0);
    std::vector<Reloc> relocs;
    std::vector<CmpStubReloc> cmp_stubs;

    // Prologue (System V AMD64: rdi=regs, rsi=consts, rdx=vm, rcx=jit_vtable)
    // Push 5 callee-saved regs (odd count => rsp is 16-byte aligned for C calls!)
    em.push_r(X64Emitter::RBX);
    em.push_r(X64Emitter::R12);
    em.push_r(X64Emitter::R13);
    em.push_r(X64Emitter::R14);
    em.push_r(X64Emitter::R15);
    em.mov_r_r(X64Emitter::RBX, X64Emitter::RDI);
    em.mov_r_r(X64Emitter::R12, X64Emitter::RSI);
    em.mov_r_r(X64Emitter::R13, X64Emitter::RDX);
    em.mov_r_r(X64Emitter::R14, X64Emitter::RCX);
    // Save entry rsp into vm->jit_bailout_rsp
    em.mov_m64_r(X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, jit_bailout_rsp)), X64Emitter::RSP);
    // Call entry function at bc_pc = 0!
    size_t entry_call = em.call_rel32();
    relocs.push_back({entry_call, 0});

    // Epilogue (shared by normal return and bailout)
    size_t epilogue_off = em.buf.size();
    em.pop_r(X64Emitter::R15);
    em.pop_r(X64Emitter::R14);
    em.pop_r(X64Emitter::R13);
    em.pop_r(X64Emitter::R12);
    em.pop_r(X64Emitter::RBX);
    em.ret();

    // Bailout stub: vm->error = 1; rsp = vm->jit_bailout_rsp; rax = 0; jmp epilogue
    size_t bailout_off = em.buf.size();
    // mov dword [r13 + offsetof(VmState, error)], 1
    em.rex(false, 0, 0, X64Emitter::R13);
    em.b(0xC7);
    em.modrm_disp(0, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, error)));
    em.u32(1);
    em.mov_r_m64(X64Emitter::RSP, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, jit_bailout_rsp)));
    em.mov_r_imm64(X64Emitter::RAX, 0);
    size_t jmp_epi = em.jmp_rel32();
    em.patch_i32(jmp_epi, static_cast<int32_t>(epilogue_off) - static_cast<int32_t>(jmp_epi + 4));

    auto emit_check_err = [&]() {
      // cmp dword [r13 + error], 0; jne bailout_off
      em.rex(false, 0, 0, X64Emitter::R13);
      em.b(0x83);
      em.modrm_disp(7, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, error)));
      em.b(0);
      size_t j = em.jcc_rel32(0x85); // jne
      em.patch_i32(j, static_cast<int32_t>(bailout_off) - static_cast<int32_t>(j + 4));
    };

    // Pre-scan branch/call targets so the register cache can be flushed
    // at every join point (target insn) during emission below. Lengths
    // here must mirror the emission switch's operand consumption.
    std::vector<char> isTarget(static_cast<size_t>(code_len) + 1, 0);
    {
      auto mark = [&](uint32_t t) {
        if (t < static_cast<uint32_t>(code_len)) isTarget[t] = 1;
      };
      int32_t wpc = 0;
      while (wpc < code_len) {
        uint32_t wins = code[wpc];
        uint8_t wop = wins & 0xFF;
        int32_t wlen = 1;
        switch (wop) {
          case OP_JMP: mark(wins >> 16); break;
          case OP_JLT: case OP_JLE: case OP_JGT: case OP_JGE: case OP_JEQ: case OP_JNE:
          case OP_JLT_IMM: case OP_JLE_IMM: case OP_JGT_IMM: case OP_JGE_IMM:
          case OP_JEQ_IMM: case OP_JNE_IMM: case OP_INC_JLT: case OP_INC_JLE:
          case OP_ADD_REG_JLE: case OP_I64_GET_JLT: case OP_I64_GET_JGT:
          case OP_U8_GET_JFALSE: case OP_U8_GET_JTRUE:
          case OP_OBJGET_JEQ_IMM: case OP_OBJGET_JNE_IMM:
          case OP_CALL_SUB_0: case OP_CALL_SUB_1: case OP_I64_SORT_CMP:
            if (wpc + 1 < code_len) mark(code[wpc + 1]);
            wlen = 2;
            break;
          case OP_CALL_SELF_1: mark(0); break;
          case OP_CALL_SELF_2: case OP_CALL_SELF_3: mark(0); wlen = 2; break;
          case OP_CALL_SUB_2: case OP_CALL_SUB_3:
            if (wpc + 1 < code_len) mark(code[wpc + 1] & 0xFFFF);
            wlen = 2;
            break;
          case OP_CALL_SUB_N:
            if (wpc + 1 < code_len) mark(code[wpc + 1]);
            wlen = 4;
            break;
          case OP_CALL_VIRT_0: case OP_CALL_VIRT_1: case OP_CALL_VIRT_2:
          case OP_OBJ_BINOP_IMM: case OP_OBJ_BINOP_REG:
            wlen = 2;
            break;
          case OP_CLASSID_JEQ:
            if (wpc + 2 < code_len) mark(code[wpc + 2]);
            wlen = 3;
            break;
          default: break;
        }
        wpc += wlen;
      }
      if (vtable && vtable_len > 0) {
        for (int32_t i = 0; i < vtable_len; i++) mark(vtable[i]);
      }
      mark(0);
    }

      bool ok = true;
      int32_t pc = 0;
      while (pc < code_len && ok) {
        pc_to_off[static_cast<size_t>(pc)] = em.buf.size();
        if (isTarget[static_cast<size_t>(pc)]) em.cache_flush_all();
        uint32_t ins = code[pc++];
        uint8_t op = ins & 0xFF;
        uint32_t a = (ins >> 8) & 0xFF;
        uint32_t b = (ins >> 16) & 0xFF;
        uint32_t c = ins >> 24;
        uint32_t bx = ins >> 16;
        int32_t sbx = static_cast<int32_t>(bx) - 32768;

        switch (op) {
          case OP_RET:
            em.cache_flush_all();
            em.load_r(X64Emitter::RAX, a);
            em.ret();
            break;
          case OP_RET_VOID:
            em.cache_flush_all();
            em.mov_r_imm64(X64Emitter::RAX, 0);
            em.ret();
            break;
          case OP_LOAD_IMM:
            em.mov_r_imm64(X64Emitter::RAX, sbx);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_LOAD_CONST:
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::R12, static_cast<int32_t>(bx * 8));
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_MOV:
            em.load_r(X64Emitter::RAX, b);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_ADD:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x01, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SUB:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x29, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_MUL:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.imul_r_r(X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_TDIV:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0x99); // cqo
            em.b(0x48); em.b(0xF7); em.b(0xF9); // idiv rcx
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_MOD:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0x99); // cqo
            em.b(0x48); em.b(0xF7); em.b(0xF9); // idiv rcx
            em.store_r(a, X64Emitter::RDX);
            break;
          case OP_AND:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x21, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_OR:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x09, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_XOR:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x31, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SHL:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xD3); em.b(0xE0); // shl rax, cl
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SHR:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xD3); em.b(0xF8); // sar rax, cl
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_USHR:
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xD3); em.b(0xE8); // shr rax, cl
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_ADD_IMM:
            em.load_r(X64Emitter::RAX, b);
            em.add_r_imm32(X64Emitter::RAX, static_cast<int32_t>(c) - 128);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SUB_IMM:
            em.load_r(X64Emitter::RAX, b);
            em.sub_r_imm32(X64Emitter::RAX, static_cast<int32_t>(c) - 128);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_MUL_IMM: {
            int32_t imm = static_cast<int32_t>(c) - 128;
            if (imm == 0) {
              em.cache_invalidate(X64Emitter::RAX);
              em.b(0x31); em.b(0xC0); // xor eax, eax
            } else {
              em.load_r(X64Emitter::RAX, b);
              if (imm == 1) {
                // no-op
              } else if (imm == -1) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0xF7); em.b(0xD8); // neg rax
              } else if (imm == 2) {
                em.alu_r_r(0x01, X64Emitter::RAX, X64Emitter::RAX); // add rax, rax
              } else if (imm == 3) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x8D); em.b(0x04); em.b(0x40); // lea rax, [rax + rax*2]
              } else if (imm == 4) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0xC1); em.b(0xE0); em.b(2); // shl rax, 2
              } else if (imm == 5) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x8D); em.b(0x04); em.b(0x80); // lea rax, [rax + rax*4]
              } else if (imm == 8) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0xC1); em.b(0xE0); em.b(3); // shl rax, 3
              } else if (imm == 9) {
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x8D); em.b(0x04); em.b(0xC0); // lea rax, [rax + rax*8]
              } else {
                em.imul_r_r_imm32(X64Emitter::RAX, X64Emitter::RAX, imm);
              }
            }
            em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_AND_CONST:
            em.load_r(X64Emitter::RAX, b);
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::R12, static_cast<int32_t>(c * 8));
            em.alu_r_r(0x21, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SHR_IMM:
            em.load_r(X64Emitter::RAX, b);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xC1); em.b(0xF8); em.b(static_cast<uint8_t>(c));
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_SHL_IMM:
            em.load_r(X64Emitter::RAX, b);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xC1); em.b(0xE0); em.b(static_cast<uint8_t>(c));
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_INC:
            em.load_r(X64Emitter::RAX, a);
            em.add_r_imm32(X64Emitter::RAX, sbx);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_NEG:
            em.load_r(X64Emitter::RAX, b);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xF7); em.b(0xD8); // neg rax
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_BIT_NOT:
            em.load_r(X64Emitter::RAX, b);
            em.cache_invalidate(X64Emitter::RAX);
            em.b(0x48); em.b(0xF7); em.b(0xD0); // not rax
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_JMP:
            relocs.push_back({em.jmp_rel32(), bx});
            break;
          case OP_JLT: case OP_JLE: case OP_JGT: case OP_JGE: case OP_JEQ: case OP_JNE: {
            uint32_t target = code[pc++];
            static const uint8_t cc[6] = {0x8C, 0x8E, 0x8F, 0x8D, 0x84, 0x85};
            em.load_r(X64Emitter::RAX, a);
            em.load_r(X64Emitter::RCX, b);
            em.cmp_r_r(X64Emitter::RAX, X64Emitter::RCX);
            relocs.push_back({em.jcc_rel32(cc[op - OP_JLT]), target});
            break;
          }
          case OP_JLT_IMM: case OP_JLE_IMM: case OP_JGT_IMM:
          case OP_JGE_IMM: case OP_JEQ_IMM: case OP_JNE_IMM: {
            uint32_t target = code[pc++];
            static const uint8_t cc[6] = {0x8C, 0x8E, 0x8F, 0x8D, 0x84, 0x85};
            em.load_r(X64Emitter::RAX, a);
            em.cmp_r_imm32(X64Emitter::RAX, static_cast<int32_t>(b) - 128);
            relocs.push_back({em.jcc_rel32(cc[op - OP_JLT_IMM]), target});
            break;
          }
          case OP_INC_JLT:
          case OP_INC_JLE: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RAX, a);
            em.add_r_imm32(X64Emitter::RAX, static_cast<int32_t>(c) - 128);
            em.store_r(a, X64Emitter::RAX);
            em.load_r(X64Emitter::RCX, b);
            em.cmp_r_r(X64Emitter::RAX, X64Emitter::RCX);
            relocs.push_back({em.jcc_rel32(op == OP_INC_JLT ? 0x8C : 0x8E), target});
            break;
          }
          case OP_ADD_REG_JLE: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RAX, a);
            em.load_r(X64Emitter::RCX, c);
            em.alu_r_r(0x01, X64Emitter::RAX, X64Emitter::RCX);
            em.store_r(a, X64Emitter::RAX);
            em.load_r(X64Emitter::RCX, b);
            em.cmp_r_r(X64Emitter::RAX, X64Emitter::RCX);
            relocs.push_back({em.jcc_rel32(0x8E), target});
            break;
          }
          case OP_NEW_I64_LIST:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, b);
            em.load_r(X64Emitter::RDX, c);
            em.call_abs(reinterpret_cast<void*>(helper_new_i64_list));
            emit_check_err();
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_NEW_U8_LIST:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, b);
            em.mov_r_imm64(X64Emitter::RDX, c);
            em.call_abs(reinterpret_cast<void*>(helper_new_u8_list));
            emit_check_err();
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_NEW_PTR_LIST:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, b);
            em.mov_r_imm64(X64Emitter::RDX, 0);
            em.call_abs(reinterpret_cast<void*>(helper_new_i64_list));
            emit_check_err();
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_I64_GET:
            em.load_r(X64Emitter::RCX, b);
            em.load_r(X64Emitter::RDX, c);
            em.mov_r_m64_idx8(X64Emitter::RAX, X64Emitter::RCX, X64Emitter::RDX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_I64_SET:
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RDX, b);
            em.load_r(X64Emitter::RAX, c);
            em.mov_m64_idx8_r(X64Emitter::RCX, X64Emitter::RDX, X64Emitter::RAX);
            break;
          case OP_U8_GET:
            em.load_r(X64Emitter::RCX, b);
            em.load_r(X64Emitter::RDX, c);
            em.movzx_r_m8_idx(X64Emitter::RAX, X64Emitter::RCX, X64Emitter::RDX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_U8_SET:
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RDX, b);
            em.load_r(X64Emitter::RAX, c);
            em.mov_m8_idx_r(X64Emitter::RCX, X64Emitter::RDX, X64Emitter::RAX);
            break;
          case OP_U8_SET_IMM:
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RDX, b);
            em.mov_m8_idx_imm(X64Emitter::RCX, X64Emitter::RDX, static_cast<uint8_t>(c));
            break;
          case OP_I64_GET_JLT:
          case OP_I64_GET_JGT: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RDX, b);
            em.mov_r_m64_idx8(X64Emitter::RAX, X64Emitter::RCX, X64Emitter::RDX);
            em.load_r(X64Emitter::RCX, c);
            em.cmp_r_r(X64Emitter::RAX, X64Emitter::RCX);
            relocs.push_back({em.jcc_rel32(op == OP_I64_GET_JLT ? 0x8C : 0x8F), target});
            break;
          }
          case OP_U8_GET_JFALSE:
          case OP_U8_GET_JTRUE: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RDX, b);
            em.movzx_r_m8_idx(X64Emitter::RAX, X64Emitter::RCX, X64Emitter::RDX);
            em.cmp_r_imm32(X64Emitter::RAX, 0);
            relocs.push_back({em.jcc_rel32(op == OP_U8_GET_JFALSE ? 0x84 : 0x85), target});
            break;
          }
          case OP_CALL_SELF_1:
            em.load_r(X64Emitter::RAX, b);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(c * 8));
            em.store_r(0, X64Emitter::RAX);
            relocs.push_back({em.call_rel32(), 0});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(c * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          case OP_CALL_SELF_2: {
            uint32_t stride = code[pc++];
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::RCX);
            relocs.push_back({em.call_rel32(), 0});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SELF_3: {
            uint32_t w1 = code[pc++];
            uint32_t stride = w1 >> 8;
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.load_r(X64Emitter::RDX, w1 & 0xFF);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::RCX);
            em.store_r(2, X64Emitter::RDX);
            relocs.push_back({em.call_rel32(), 0});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SUB_0: {
            uint32_t target = code[pc++];
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(b * 8));
            relocs.push_back({em.call_rel32(), target});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(b * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SUB_1: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RAX, b);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(c * 8));
            em.store_r(0, X64Emitter::RAX);
            relocs.push_back({em.call_rel32(), target});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(c * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SUB_2: {
            uint32_t w1 = code[pc++];
            uint32_t target = w1 & 0xFFFF;
            uint32_t stride = w1 >> 16;
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::RCX);
            relocs.push_back({em.call_rel32(), target});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SUB_3: {
            uint32_t w1 = code[pc++];
            uint32_t target = w1 & 0xFFFF;
            uint32_t a2 = (w1 >> 16) & 0xFF;
            uint32_t stride = w1 >> 24;
            em.load_r(X64Emitter::RAX, b);
            em.load_r(X64Emitter::RCX, c);
            em.load_r(X64Emitter::RDX, a2);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::RCX);
            em.store_r(2, X64Emitter::RDX);
            relocs.push_back({em.call_rel32(), target});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_SUB_N: {
            uint32_t target = code[pc++];
            uint32_t w2 = code[pc++];
            uint32_t w3 = code[pc++];
            uint32_t argc = b;
            uint32_t stride = c;
            // Copy args into callee frame BEFORE advancing rbx (safe because callee >= stride!)
            for (uint32_t i = 0; i < argc && i < 8; i++) {
              uint32_t src_r = (i < 4) ? ((w2 >> (i * 8)) & 0xFF) : ((w3 >> ((i - 4) * 8)) & 0xFF);
              em.load_r(X64Emitter::RAX, src_r);
              em.store_r(stride + i, X64Emitter::RAX);
            }
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            relocs.push_back({em.call_rel32(), target});
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_BAILOUT: {
            size_t j = em.jmp_rel32();
            em.patch_i32(j, static_cast<int32_t>(bailout_off) - static_cast<int32_t>(j + 4));
            break;
          }
          case OP_NEW_OBJ:
            if (c <= 16) {
              int32_t bytes = static_cast<int32_t>((c + 1) * 8);
              em.mov_r_m64(X64Emitter::RAX, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, arena_pos)));
              em.add_r_imm32(X64Emitter::RAX, 7);
              em.b(0x48); em.b(0x83); em.b(0xE0); em.b(0xF8); // and rax, -8
              em.lea_r_disp(X64Emitter::RCX, X64Emitter::RAX, bytes);
              em.rex_w(X64Emitter::RCX, X64Emitter::R13);
              em.b(0x3B); // cmp rcx, [r13 + arena_cap]
              em.modrm_disp(X64Emitter::RCX, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, arena_cap)));
              {
                size_t j = em.jcc_rel32(0x87); // ja bailout
                em.patch_i32(j, static_cast<int32_t>(bailout_off) - static_cast<int32_t>(j + 4));
              }
              em.mov_m64_r(X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, arena_pos)), X64Emitter::RCX);
              em.rex_w(X64Emitter::RAX, X64Emitter::R13);
              em.b(0x03); // add rax, [r13 + arena]
              em.modrm_disp(X64Emitter::RAX, X64Emitter::R13, static_cast<int32_t>(offsetof(VmState, arena)));
              // mov qword [rax], class_id
              em.b(0x48); em.b(0xC7); em.b(0x00); em.u32(b);
              if (c > 0) {
                em.b(0x31); em.b(0xD2); // xor edx, edx
                for (uint32_t fi = 1; fi <= c; fi++) {
                  em.mov_m64_r(X64Emitter::RAX, static_cast<int32_t>(fi * 8), X64Emitter::RDX);
                }
              }
              em.add_r_imm32(X64Emitter::RAX, 8);
              em.store_r(a, X64Emitter::RAX);
            } else {
              em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
              em.mov_r_imm64(X64Emitter::RSI, b);
              em.mov_r_imm64(X64Emitter::RDX, c);
              em.call_abs(reinterpret_cast<void*>(helper_new_obj));
              emit_check_err();
              em.store_r(a, X64Emitter::RAX);
            }
            break;
          case OP_OBJ_GET:
            em.load_r(X64Emitter::RCX, b);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, static_cast<int32_t>(c * 8));
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_OBJ_SET:
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RAX, c);
            em.mov_m64_r(X64Emitter::RCX, static_cast<int32_t>(b * 8), X64Emitter::RAX);
            break;
          case OP_CALL_VIRT_0: {
            uint32_t stride = code[pc++];
            em.load_r(X64Emitter::RAX, b); // obj
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::RAX, -8); // classId
            if (vtable_stride > 1) {
              if ((vtable_stride & (vtable_stride - 1)) == 0) {
                uint8_t sh = 0;
                int32_t t = vtable_stride;
                while (t > 1) { t >>= 1; sh++; }
                em.cache_invalidate(X64Emitter::RCX);
                em.b(0x48); em.b(0xC1); em.b(0xE1); em.b(sh); // shl rcx, sh
              } else {
                em.imul_r_r_imm32(X64Emitter::RCX, X64Emitter::RCX, vtable_stride);
              }
            }
            if (c != 0) em.add_r_imm32(X64Emitter::RCX, static_cast<int32_t>(c));
            em.mov_r_m64_idx8(X64Emitter::RDX, X64Emitter::R14, X64Emitter::RCX);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.cache_flush_all(); em.b(0xFF); em.b(0xD2); // call rdx
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_VIRT_1: {
            uint32_t w1 = code[pc++];
            uint32_t vslot = w1 & 0xFFFF;
            uint32_t stride = w1 >> 16;
            em.load_r(X64Emitter::RAX, b); // obj
            em.load_r(X64Emitter::R8, c);  // arg0
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::RAX, -8); // classId
            if (vtable_stride > 1) {
              if ((vtable_stride & (vtable_stride - 1)) == 0) {
                uint8_t sh = 0;
                int32_t t = vtable_stride;
                while (t > 1) { t >>= 1; sh++; }
                em.cache_invalidate(X64Emitter::RCX);
                em.b(0x48); em.b(0xC1); em.b(0xE1); em.b(sh); // shl rcx, sh
              } else {
                em.imul_r_r_imm32(X64Emitter::RCX, X64Emitter::RCX, vtable_stride);
              }
            }
            if (vslot != 0) em.add_r_imm32(X64Emitter::RCX, static_cast<int32_t>(vslot));
            em.mov_r_m64_idx8(X64Emitter::RDX, X64Emitter::R14, X64Emitter::RCX);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::R8);
            em.cache_flush_all(); em.b(0xFF); em.b(0xD2); // call rdx
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_CALL_VIRT_2: {
            uint32_t w1 = code[pc++];
            uint32_t a1 = w1 & 0xFF;
            uint32_t vslot = (w1 >> 8) & 0xFF;
            uint32_t stride = w1 >> 16;
            em.load_r(X64Emitter::RAX, b); // obj
            em.load_r(X64Emitter::R8, c);  // arg0
            em.load_r(X64Emitter::R9, a1); // arg1
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::RAX, -8); // classId
            if (vtable_stride > 1) {
              if ((vtable_stride & (vtable_stride - 1)) == 0) {
                uint8_t sh = 0;
                int32_t t = vtable_stride;
                while (t > 1) { t >>= 1; sh++; }
                em.cache_invalidate(X64Emitter::RCX);
                em.b(0x48); em.b(0xC1); em.b(0xE1); em.b(sh); // shl rcx, sh
              } else {
                em.imul_r_r_imm32(X64Emitter::RCX, X64Emitter::RCX, vtable_stride);
              }
            }
            if (vslot != 0) em.add_r_imm32(X64Emitter::RCX, static_cast<int32_t>(vslot));
            em.mov_r_m64_idx8(X64Emitter::RDX, X64Emitter::R14, X64Emitter::RCX);
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.add_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            em.store_r(0, X64Emitter::RAX);
            em.store_r(1, X64Emitter::R8);
            em.store_r(2, X64Emitter::R9);
            em.cache_flush_all(); em.b(0xFF); em.b(0xD2); // call rdx
            em.cache_flush_all();  // frame base (rbx) changes: cached slots are frame-relative
            em.sub_r_imm32(X64Emitter::RBX, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, X64Emitter::RAX);
            break;
          }
          case OP_VEC_NEW:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.mov_r_imm64(X64Emitter::RSI, b);
            em.call_abs(reinterpret_cast<void*>(helper_vec_new));
            emit_check_err();
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_VEC_PUSH:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, a);
            em.load_r(X64Emitter::RDX, b);
            em.call_abs(reinterpret_cast<void*>(helper_vec_push));
            emit_check_err();
            break;
          case OP_VEC_ADD_ALL:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, a);
            em.load_r(X64Emitter::RDX, b);
            em.call_abs(reinterpret_cast<void*>(helper_vec_add_all));
            emit_check_err();
            break;
          case OP_VEC_LEN:
            em.load_r(X64Emitter::RCX, b);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, static_cast<int32_t>(offsetof(Vec, len)));
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_VEC_GET:
            em.load_r(X64Emitter::RCX, b);
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::RCX, static_cast<int32_t>(offsetof(Vec, data)));
            em.load_r(X64Emitter::RDX, c);
            em.mov_r_m64_idx8(X64Emitter::RAX, X64Emitter::RCX, X64Emitter::RDX);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_VEC_SET:
            em.load_r(X64Emitter::RCX, a);
            em.mov_r_m64(X64Emitter::RCX, X64Emitter::RCX, static_cast<int32_t>(offsetof(Vec, data)));
            em.load_r(X64Emitter::RDX, b);
            em.load_r(X64Emitter::RAX, c);
            em.mov_m64_idx8_r(X64Emitter::RCX, X64Emitter::RDX, X64Emitter::RAX);
            break;
          case OP_OBJ_INC:
            em.load_r(X64Emitter::RCX, a);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, static_cast<int32_t>(b * 8));
            em.add_r_imm32(X64Emitter::RAX, static_cast<int32_t>(c) - 128);
            em.mov_m64_r(X64Emitter::RCX, static_cast<int32_t>(b * 8), X64Emitter::RAX);
            break;
          case OP_OBJ_BINOP_IMM: {
            uint32_t imm32 = code[pc++];
            int32_t imm = static_cast<int32_t>(imm32);
            em.load_r(X64Emitter::R9, a);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::R9, static_cast<int32_t>(b * 8));
            switch (c) {
              case BOP_ADD: em.add_r_imm32(X64Emitter::RAX, imm); break;
              case BOP_SUB: em.sub_r_imm32(X64Emitter::RAX, imm); break;
              case BOP_MUL: em.imul_r_r_imm32(X64Emitter::RAX, X64Emitter::RAX, imm); break;
              case BOP_AND: em.alu_r_imm32(4, X64Emitter::RAX, imm); break;
              case BOP_OR: em.alu_r_imm32(1, X64Emitter::RAX, imm); break;
              case BOP_XOR: em.alu_r_imm32(6, X64Emitter::RAX, imm); break;
              case BOP_SHL: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xC1); em.b(0xE0); em.b(static_cast<uint8_t>(imm)); break;
              case BOP_SHR: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xC1); em.b(0xF8); em.b(static_cast<uint8_t>(imm)); break;
              case BOP_USHR: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xC1); em.b(0xE8); em.b(static_cast<uint8_t>(imm)); break;
              case BOP_TDIV:
                em.mov_r_imm64(X64Emitter::RCX, imm);
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x99);
                em.b(0x48); em.b(0xF7); em.b(0xF9);
                break;
              default:
                em.mov_r_imm64(X64Emitter::RCX, imm);
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x99);
                em.b(0x48); em.b(0xF7); em.b(0xF9);
                em.mov_r_r(X64Emitter::RAX, X64Emitter::RDX);
                break;
            }
            em.mov_m64_r(X64Emitter::R9, static_cast<int32_t>(b * 8), X64Emitter::RAX);
            break;
          }
          case OP_OBJ_BINOP_REG: {
            uint32_t src = code[pc++];
            em.load_r(X64Emitter::R9, a);
            em.load_r(X64Emitter::RCX, src);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::R9, static_cast<int32_t>(b * 8));
            switch (c) {
              case BOP_ADD: em.alu_r_r(0x01, X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_SUB: em.alu_r_r(0x29, X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_MUL: em.imul_r_r(X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_AND: em.alu_r_r(0x21, X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_OR: em.alu_r_r(0x09, X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_XOR: em.alu_r_r(0x31, X64Emitter::RAX, X64Emitter::RCX); break;
              case BOP_SHL: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xD3); em.b(0xE0); break;
              case BOP_SHR: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xD3); em.b(0xF8); break;
              case BOP_USHR: em.cache_invalidate(X64Emitter::RAX); em.b(0x48); em.b(0xD3); em.b(0xE8); break;
              case BOP_TDIV:
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x99);
                em.b(0x48); em.b(0xF7); em.b(0xF9);
                break;
              default:
                em.cache_invalidate(X64Emitter::RAX);
                em.b(0x48); em.b(0x99);
                em.b(0x48); em.b(0xF7); em.b(0xF9);
                em.mov_r_r(X64Emitter::RAX, X64Emitter::RDX);
                break;
            }
            em.mov_m64_r(X64Emitter::R9, static_cast<int32_t>(b * 8), X64Emitter::RAX);
            break;
          }
          case OP_OBJGET_JEQ_IMM:
          case OP_OBJGET_JNE_IMM: {
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RCX, a);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, static_cast<int32_t>(b * 8));
            em.cmp_r_imm32(X64Emitter::RAX, static_cast<int32_t>(c) - 128);
            relocs.push_back({em.jcc_rel32(op == OP_OBJGET_JEQ_IMM ? 0x84 : 0x85), target});
            break;
          }
          case OP_LIST_LEN:
            em.load_r(X64Emitter::RCX, b);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, -8);
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_LIST_COPY:
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, b);
            em.call_abs(reinterpret_cast<void*>(helper_list_copy));
            emit_check_err();
            em.store_r(a, X64Emitter::RAX);
            break;
          case OP_CLASSID_JEQ: {
            uint32_t class_id = code[pc++];
            uint32_t target = code[pc++];
            em.load_r(X64Emitter::RCX, a);
            em.mov_r_m64(X64Emitter::RAX, X64Emitter::RCX, -8);
            em.cmp_r_imm32(X64Emitter::RAX, static_cast<int32_t>(class_id));
            relocs.push_back({em.jcc_rel32(0x84), target});
            break;
          }
          case OP_LIST_SET_LEN:
            em.load_r(X64Emitter::RCX, a);
            em.load_r(X64Emitter::RAX, b);
            em.mov_m64_r(X64Emitter::RCX, -8, X64Emitter::RAX);
            break;
          case OP_I64_SORT:
            em.load_r(X64Emitter::RDI, a);
            em.mov_r_imm64(X64Emitter::RSI, b);
            em.call_abs(reinterpret_cast<void*>(helper_i64_sort));
            break;
          case OP_I64_SORT_CMP: {
            uint32_t target = code[pc++];
            em.mov_r_r(X64Emitter::RDI, X64Emitter::R13);
            em.load_r(X64Emitter::RSI, a);
            em.lea_r_disp(X64Emitter::RDX, X64Emitter::RBX, static_cast<int32_t>(b * 8));
            em.mov_r_r(X64Emitter::RCX, X64Emitter::R12);
            em.mov_r_r(X64Emitter::R8, X64Emitter::R14);
            size_t lea_pos = em.lea_rip_rel32(X64Emitter::R9);
            cmp_stubs.push_back({lea_pos, target});
            em.call_abs(reinterpret_cast<void*>(helper_i64_sort_cmp_jit));
            emit_check_err();
            break;
          }
          default:
            ok = false;
            break;
        }
      }

      if (!ok) {
        e.state.store(2, std::memory_order_release);
        return &e;
      }

      // Emit C-callable JitEntryFn stubs for OP_I64_SORT_CMP comparators.
      for (const CmpStubReloc& cs : cmp_stubs) {
        size_t stub_off = em.buf.size();
        em.patch_i32(cs.lea_patch_pos, static_cast<int32_t>(stub_off) - static_cast<int32_t>(cs.lea_patch_pos + 4));
        em.push_r(X64Emitter::RBX);
        em.push_r(X64Emitter::R12);
        em.push_r(X64Emitter::R13);
        em.push_r(X64Emitter::R14);
        em.push_r(X64Emitter::R15);
        em.mov_r_r(X64Emitter::RBX, X64Emitter::RDI);
        em.mov_r_r(X64Emitter::R12, X64Emitter::RSI);
        em.mov_r_r(X64Emitter::R13, X64Emitter::RDX);
        em.mov_r_r(X64Emitter::R14, X64Emitter::RCX);
        relocs.push_back({em.call_rel32(), cs.target_bc_pc});
        em.pop_r(X64Emitter::R15);
        em.pop_r(X64Emitter::R14);
        em.pop_r(X64Emitter::R13);
        em.pop_r(X64Emitter::R12);
        em.pop_r(X64Emitter::RBX);
        em.ret();
      }

      // Patch all relative branches & calls.
      for (const Reloc& r : relocs) {
        if (r.target_bc_pc >= static_cast<uint32_t>(code_len)) {
          e.state.store(2, std::memory_order_release);
          return &e;
        }
        size_t target_off = pc_to_off[r.target_bc_pc];
        em.patch_i32(r.patch_pos, static_cast<int32_t>(target_off) - static_cast<int32_t>(r.patch_pos + 4));
      }

      size_t sz = (em.buf.size() + 4095) & ~size_t(4095);
      void* mem = mmap(nullptr, sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
      if (mem == MAP_FAILED) {
        e.state.store(2, std::memory_order_release);
        return &e;
      }
      std::memcpy(mem, em.buf.data(), em.buf.size());
      if (mprotect(mem, sz, PROT_READ | PROT_EXEC) != 0) {
        munmap(mem, sz);
        e.state.store(2, std::memory_order_release);
        return &e;
      }

      void** jvt = nullptr;
      if (vtable && vtable_len > 0) {
        jvt = static_cast<void**>(std::malloc(static_cast<size_t>(vtable_len) * sizeof(void*)));
        auto* base = static_cast<uint8_t*>(mem);
        for (int32_t i = 0; i < vtable_len; i++) {
          uint32_t bc = vtable[i];
          jvt[i] = (bc < static_cast<uint32_t>(code_len)) ? (base + pc_to_off[bc]) : nullptr;
        }
      }

      e.fn = reinterpret_cast<JitEntryFn>(mem);
      e.jit_vtable = jvt;
      e.mmap_size = sz;
      e.failed = false;
      e.state.store(1, std::memory_order_release);
      return &e;
    }
  return nullptr;
}

#elif D4RT_HAS_ARM64_JIT
// ============================================================================
// ARM64 (AArch64) Baseline JIT Compiler (Android ARM64 / Linux ARM64 / macOS)
//   Pinned callee-saved registers:
//     x19 = int64_t* regs (current frame base)
//     x20 = const int64_t* consts
//     x21 = VmState* vm
//     x22 = void** jit_vtable (optional, for OP_CALL_VIRT_*)
//   Scratch registers: x0..x3 (args/ret), x9..x15
//   Note: internal BL/BLR call sites save/restore LR (x30) on the 16-byte
//   aligned stack so leaf functions need zero prologue/epilogue.
// ============================================================================

class Arm64Emitter {
 public:
  std::vector<uint32_t> code;

  static constexpr uint32_t X0 = 0, X1 = 1, X2 = 2, X3 = 3;
  static constexpr uint32_t X9 = 9, X10 = 10, X11 = 11, X12 = 12, X13 = 13;
  static constexpr uint32_t X19 = 19, X20 = 20, X21 = 21, X22 = 22;
  static constexpr uint32_t X29 = 29, X30 = 30, SP = 31, XZR = 31;

  static constexpr uint32_t COND_EQ = 0x0;
  static constexpr uint32_t COND_NE = 0x1;
  static constexpr uint32_t COND_GE = 0xA;
  static constexpr uint32_t COND_LT = 0xB;
  static constexpr uint32_t COND_GT = 0xC;
  static constexpr uint32_t COND_LE = 0xD;

  void emit(uint32_t ins) { code.push_back(ins); }
  size_t pos() const { return code.size(); }

  void mov_r(uint32_t rd, uint32_t rm) {
    if (rd != rm) emit(0xAA0003E0u | (rm << 16) | rd); // ORR rd, XZR, rm
  }
  void mov_from_sp(uint32_t rd) { emit(0x910003E0u | rd); } // ADD rd, SP, #0
  void mov_to_sp(uint32_t rn) { emit(0x9100001Fu | (rn << 5)); } // ADD SP, rn, #0

  void mov_imm64(uint32_t rd, int64_t imm) {
    uint64_t u = static_cast<uint64_t>(imm);
    if (u <= 0xFFFFu) {
      emit(0xD2800000u | (static_cast<uint32_t>(u) << 5) | rd); // MOVZ
      return;
    }
    if (imm < 0 && imm >= -65536) {
      uint32_t inv = static_cast<uint32_t>(~u) & 0xFFFFu;
      emit(0x92800000u | (inv << 5) | rd); // MOVN
      return;
    }
    bool first = true;
    for (uint32_t hw = 0; hw < 4; hw++) {
      uint32_t part = static_cast<uint32_t>((u >> (hw * 16)) & 0xFFFFu);
      if (part != 0 || (hw == 3 && first)) {
        if (first) {
          emit(0xD2800000u | (hw << 21) | (part << 5) | rd); // MOVZ
          first = false;
        } else {
          emit(0xF2800000u | (hw << 21) | (part << 5) | rd); // MOVK
        }
      }
    }
  }

  // Signed 32-bit immediate add/sub (falls back to X13 temp if |imm| > 4095).
  void add_imm(uint32_t rd, uint32_t rn, int32_t imm) {
    if (imm == 0) {
      mov_r(rd, rn);
    } else if (imm > 0 && imm <= 4095) {
      emit(0x91000000u | (static_cast<uint32_t>(imm) << 10) | (rn << 5) | rd);
    } else if (imm < 0 && -imm <= 4095) {
      emit(0xD1000000u | (static_cast<uint32_t>(-imm) << 10) | (rn << 5) | rd);
    } else {
      mov_imm64(X13, imm);
      add_r(rd, rn, X13);
    }
  }
  void sub_imm(uint32_t rd, uint32_t rn, int32_t imm) { add_imm(rd, rn, -imm); }

  void add_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x8B000000u | (rm << 16) | (rn << 5) | rd); }
  void sub_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0xCB000000u | (rm << 16) | (rn << 5) | rd); }
  void mul_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x9B007C00u | (rm << 16) | (rn << 5) | rd); }
  void sdiv_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x9AC00C00u | (rm << 16) | (rn << 5) | rd); }
  void msub_r(uint32_t rd, uint32_t rn, uint32_t rm, uint32_t ra) {
    emit(0x9B008000u | (rm << 16) | (ra << 10) | (rn << 5) | rd);
  }
  void and_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x8A000000u | (rm << 16) | (rn << 5) | rd); }
  void orr_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0xAA000000u | (rm << 16) | (rn << 5) | rd); }
  void eor_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0xCA000000u | (rm << 16) | (rn << 5) | rd); }
  void neg_r(uint32_t rd, uint32_t rm) { emit(0xCB0003E0u | (rm << 16) | rd); }
  void mvn_r(uint32_t rd, uint32_t rm) { emit(0xAA2003E0u | (rm << 16) | rd); }
  void lslv_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x9AC02000u | (rm << 16) | (rn << 5) | rd); }
  void asrv_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x9AC02800u | (rm << 16) | (rn << 5) | rd); }
  void lsrv_r(uint32_t rd, uint32_t rn, uint32_t rm) { emit(0x9AC02400u | (rm << 16) | (rn << 5) | rd); }
  void lsl_imm(uint32_t rd, uint32_t rn, uint32_t sh) {
    sh &= 63;
    if (sh == 0) {
      mov_r(rd, rn);
    } else {
      emit(0xD3400000u | (((64 - sh) & 63) << 16) | ((63 - sh) << 10) | (rn << 5) | rd);
    }
  }
  void asr_imm(uint32_t rd, uint32_t rn, uint32_t sh) {
    sh &= 63;
    if (sh == 0) {
      mov_r(rd, rn);
    } else {
      emit(0x9340FC00u | (sh << 16) | (rn << 5) | rd);
    }
  }

  // 64-bit loads/stores (unsigned scaled offset: byte_off must be multiple of 8, < 32768)
  void ldr_uoff64(uint32_t rt, uint32_t rn, uint32_t byte_off) {
    uint32_t idx = byte_off >> 3;
    if (idx < 4096) {
      emit(0xF9400000u | (idx << 10) | (rn << 5) | rt);
    } else {
      mov_imm64(X13, idx);
      ldr_idx8(rt, rn, X13);
    }
  }
  void str_uoff64(uint32_t rt, uint32_t rn, uint32_t byte_off) {
    uint32_t idx = byte_off >> 3;
    if (idx < 4096) {
      emit(0xF9000000u | (idx << 10) | (rn << 5) | rt);
    } else {
      mov_imm64(X13, idx);
      str_idx8(rt, rn, X13);
    }
  }
  void ldur64(uint32_t rt, uint32_t rn, int32_t simm9) {
    emit(0xF8400000u | ((static_cast<uint32_t>(simm9) & 0x1FFu) << 12) | (rn << 5) | rt);
  }
  void ldr_uoff32(uint32_t rt, uint32_t rn, uint32_t byte_off) {
    emit(0xB9400000u | (((byte_off >> 2) & 0xFFFu) << 10) | (rn << 5) | rt);
  }
  void str_uoff32(uint32_t rt, uint32_t rn, uint32_t byte_off) {
    emit(0xB9000000u | (((byte_off >> 2) & 0xFFFu) << 10) | (rn << 5) | rt);
  }
  void ldr_idx8(uint32_t rt, uint32_t rn, uint32_t rm) { emit(0xF8607800u | (rm << 16) | (rn << 5) | rt); }
  void str_idx8(uint32_t rt, uint32_t rn, uint32_t rm) { emit(0xF8207800u | (rm << 16) | (rn << 5) | rt); }
  void ldrb_idx(uint32_t rt, uint32_t rn, uint32_t rm) { emit(0x38606800u | (rm << 16) | (rn << 5) | rt); }
  void strb_idx(uint32_t rt, uint32_t rn, uint32_t rm) { emit(0x38206800u | (rm << 16) | (rn << 5) | rt); }

  void load_r(uint32_t rt, uint32_t vm_reg) { ldr_uoff64(rt, X19, vm_reg * 8); }
  void store_r(uint32_t vm_reg, uint32_t rt) { str_uoff64(rt, X19, vm_reg * 8); }

  void stp_pre(uint32_t rt1, uint32_t rt2, int32_t byte_off) {
    uint32_t imm7 = static_cast<uint32_t>(byte_off >> 3) & 0x7Fu;
    emit(0xA9800000u | (imm7 << 15) | (rt2 << 10) | (SP << 5) | rt1);
  }
  void ldp_post(uint32_t rt1, uint32_t rt2, int32_t byte_off) {
    uint32_t imm7 = static_cast<uint32_t>(byte_off >> 3) & 0x7Fu;
    emit(0xA8C00000u | (imm7 << 15) | (rt2 << 10) | (SP << 5) | rt1);
  }

  void cmp_r(uint32_t rn, uint32_t rm) { emit(0xEB00001Fu | (rm << 16) | (rn << 5)); }
  void cmp_imm(uint32_t rn, int32_t imm) {
    if (imm >= 0 && imm <= 4095) {
      emit(0xF100001Fu | (static_cast<uint32_t>(imm) << 10) | (rn << 5));
    } else if (imm < 0 && -imm <= 4095) {
      emit(0xB100001Fu | (static_cast<uint32_t>(-imm) << 10) | (rn << 5));
    } else {
      mov_imm64(X13, imm);
      cmp_r(rn, X13);
    }
  }

  size_t b_placeholder() { size_t p = pos(); emit(0x14000000u); return p; }
  size_t bl_placeholder() { size_t p = pos(); emit(0x94000000u); return p; }
  size_t bcond_placeholder(uint32_t cond) { size_t p = pos(); emit(0x54000000u | cond); return p; }

  void patch_b26(size_t p, size_t target_idx) {
    int32_t diff = static_cast<int32_t>(target_idx) - static_cast<int32_t>(p);
    code[p] = (code[p] & 0xFC000000u) | (static_cast<uint32_t>(diff) & 0x03FFFFFFu);
  }
  void patch_b19(size_t p, size_t target_idx) {
    int32_t diff = static_cast<int32_t>(target_idx) - static_cast<int32_t>(p);
    code[p] = (code[p] & 0xFF00001Fu) | ((static_cast<uint32_t>(diff) & 0x7FFFFu) << 5);
  }

  void blr(uint32_t rn) { emit(0xD63F0000u | (rn << 5)); }
  void ret() { emit(0xD65F03C0u); }

  void stur64(uint32_t rt, uint32_t rn, int32_t simm9) {
    uint32_t imm9 = static_cast<uint32_t>(simm9) & 0x1FFu;
    emit(0xF8000000u | (imm9 << 12) | (rn << 5) | rt);
  }
  size_t adr_placeholder(uint32_t rd) { size_t p = pos(); emit(0x10000000u | rd); return p; }
  void patch_adr(size_t p, size_t target_idx) {
    int32_t byte_diff = (static_cast<int32_t>(target_idx) - static_cast<int32_t>(p)) * 4;
    uint32_t u = static_cast<uint32_t>(byte_diff);
    uint32_t immlo = u & 3u;
    uint32_t immhi = (u >> 2) & 0x7FFFFu;
    code[p] = (code[p] & 0x9F00001Fu) | (immlo << 29) | (immhi << 5);
  }

  void call_c_helper(void* fn) {
    stp_pre(X30, XZR, -16);
    mov_imm64(X12, reinterpret_cast<intptr_t>(fn));
    blr(X12);
    ldp_post(X30, XZR, 16);
  }
};

struct Arm64Reloc {
  size_t patch_idx;
  uint32_t target_bc_pc;
  bool is_cond; // true => b.cond (19-bit), false => b/bl (26-bit)
};

struct Arm64CmpStubReloc {
  size_t adr_idx;
  uint32_t target_bc_pc;
};

static JitCacheEntry* jit_compile_or_get(
    const uint32_t* code,
    int32_t code_len,
    const uint32_t* vtable,
    int32_t vtable_stride,
    int32_t vtable_len) {
  (void)vtable_stride;
  size_t slot = (reinterpret_cast<uintptr_t>(code) >> 4) & (kJitCacheSize - 1);
  for (size_t probe = 0; probe < 16; probe++) {
    JitCacheEntry& e = g_jit_cache[(slot + probe) & (kJitCacheSize - 1)];
    int st = e.state.load(std::memory_order_acquire);
    if (st == 0) break;
    if (e.code_key == code) return &e;
  }

  std::lock_guard<std::mutex> lock(g_jit_mutex);
  for (size_t probe = 0; probe < 16; probe++) {
    JitCacheEntry& e = g_jit_cache[(slot + probe) & (kJitCacheSize - 1)];
    int st = e.state.load(std::memory_order_relaxed);
    if (st != 0) {
      if (e.code_key == code) return &e;
      continue;
    }
    e.code_key = code;
    e.failed = true;

    Arm64Emitter em;
    std::vector<size_t> pc_to_idx(static_cast<size_t>(code_len) + 1, 0);
    std::vector<Arm64Reloc> relocs;
    std::vector<Arm64CmpStubReloc> cmp_stubs;

      // Prologue (AAPCS64: x0=regs, x1=consts, x2=vm, x3=jit_vtable)
      em.stp_pre(Arm64Emitter::X29, Arm64Emitter::X30, -16);
      em.stp_pre(Arm64Emitter::X19, Arm64Emitter::X20, -16);
      em.stp_pre(Arm64Emitter::X21, Arm64Emitter::X22, -16);
      em.mov_r(Arm64Emitter::X19, Arm64Emitter::X0);
      em.mov_r(Arm64Emitter::X20, Arm64Emitter::X1);
      em.mov_r(Arm64Emitter::X21, Arm64Emitter::X2);
      em.mov_r(Arm64Emitter::X22, Arm64Emitter::X3);
      // Save entry SP into vm->jit_bailout_rsp
      em.mov_from_sp(Arm64Emitter::X9);
      em.str_uoff64(Arm64Emitter::X9, Arm64Emitter::X21,
                    static_cast<uint32_t>(offsetof(VmState, jit_bailout_rsp)));
      // Call entry function at bc_pc = 0
      relocs.push_back({em.bl_placeholder(), 0, false});

      // Epilogue (shared by normal return and bailout)
      size_t epilogue_idx = em.pos();
      em.ldp_post(Arm64Emitter::X21, Arm64Emitter::X22, 16);
      em.ldp_post(Arm64Emitter::X19, Arm64Emitter::X20, 16);
      em.ldp_post(Arm64Emitter::X29, Arm64Emitter::X30, 16);
      em.ret();

      // Bailout stub: vm->error = 1; sp = vm->jit_bailout_rsp; x0 = 0; b epilogue
      size_t bailout_idx = em.pos();
      em.mov_imm64(Arm64Emitter::X9, 1);
      em.str_uoff32(Arm64Emitter::X9, Arm64Emitter::X21,
                    static_cast<uint32_t>(offsetof(VmState, error)));
      em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X21,
                    static_cast<uint32_t>(offsetof(VmState, jit_bailout_rsp)));
      em.mov_to_sp(Arm64Emitter::X9);
      em.mov_imm64(Arm64Emitter::X0, 0);
      size_t b_epi = em.b_placeholder();
      em.patch_b26(b_epi, epilogue_idx);

      auto emit_check_err = [&]() {
        em.ldr_uoff32(Arm64Emitter::X9, Arm64Emitter::X21,
                      static_cast<uint32_t>(offsetof(VmState, error)));
        em.cmp_imm(Arm64Emitter::X9, 0);
        size_t j = em.bcond_placeholder(Arm64Emitter::COND_NE);
        em.patch_b19(j, bailout_idx);
      };

      bool ok = true;
      int32_t pc = 0;
      while (pc < code_len && ok) {
        pc_to_idx[static_cast<size_t>(pc)] = em.pos();
        uint32_t ins = code[pc++];
        uint8_t op = ins & 0xFF;
        uint32_t a = (ins >> 8) & 0xFF;
        uint32_t b = (ins >> 16) & 0xFF;
        uint32_t c = ins >> 24;
        uint32_t bx = ins >> 16;
        int32_t sbx = static_cast<int32_t>(bx) - 32768;

        switch (op) {
          case OP_RET:
            em.load_r(Arm64Emitter::X0, a);
            em.ret();
            break;
          case OP_RET_VOID:
            em.mov_imm64(Arm64Emitter::X0, 0);
            em.ret();
            break;
          case OP_LOAD_IMM:
            em.mov_imm64(Arm64Emitter::X9, sbx);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_LOAD_CONST:
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X20, bx * 8);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_MOV:
            em.load_r(Arm64Emitter::X9, b);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_ADD:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.add_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SUB:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.sub_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_MUL:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.mul_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_TDIV:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.sdiv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_MOD:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.sdiv_r(Arm64Emitter::X11, Arm64Emitter::X9, Arm64Emitter::X10);
            em.msub_r(Arm64Emitter::X9, Arm64Emitter::X11, Arm64Emitter::X10, Arm64Emitter::X9);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_AND:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.and_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_OR:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.orr_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_XOR:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.eor_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SHL:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.lslv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SHR:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.asrv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_USHR:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.lsrv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_ADD_IMM:
            em.load_r(Arm64Emitter::X9, b);
            em.add_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<int32_t>(c) - 128);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SUB_IMM:
            em.load_r(Arm64Emitter::X9, b);
            em.sub_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<int32_t>(c) - 128);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_MUL_IMM:
            em.load_r(Arm64Emitter::X9, b);
            em.mov_imm64(Arm64Emitter::X10, static_cast<int64_t>(c) - 128);
            em.mul_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_AND_CONST:
            em.load_r(Arm64Emitter::X9, b);
            em.ldr_uoff64(Arm64Emitter::X10, Arm64Emitter::X20, c * 8);
            em.and_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SHR_IMM:
            em.load_r(Arm64Emitter::X9, b);
            em.asr_imm(Arm64Emitter::X9, Arm64Emitter::X9, c);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_SHL_IMM:
            em.load_r(Arm64Emitter::X9, b);
            em.lsl_imm(Arm64Emitter::X9, Arm64Emitter::X9, c);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_INC:
            em.load_r(Arm64Emitter::X9, a);
            em.add_imm(Arm64Emitter::X9, Arm64Emitter::X9, sbx);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_NEG:
            em.load_r(Arm64Emitter::X9, b);
            em.neg_r(Arm64Emitter::X9, Arm64Emitter::X9);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_BIT_NOT:
            em.load_r(Arm64Emitter::X9, b);
            em.mvn_r(Arm64Emitter::X9, Arm64Emitter::X9);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_JMP:
            relocs.push_back({em.b_placeholder(), bx, false});
            break;
          case OP_JLT: case OP_JLE: case OP_JGT: case OP_JGE: case OP_JEQ: case OP_JNE: {
            uint32_t target = code[pc++];
            static const uint32_t cc[6] = {
                Arm64Emitter::COND_LT, Arm64Emitter::COND_LE, Arm64Emitter::COND_GT,
                Arm64Emitter::COND_GE, Arm64Emitter::COND_EQ, Arm64Emitter::COND_NE};
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.cmp_r(Arm64Emitter::X9, Arm64Emitter::X10);
            relocs.push_back({em.bcond_placeholder(cc[op - OP_JLT]), target, true});
            break;
          }
          case OP_JLT_IMM: case OP_JLE_IMM: case OP_JGT_IMM:
          case OP_JGE_IMM: case OP_JEQ_IMM: case OP_JNE_IMM: {
            uint32_t target = code[pc++];
            static const uint32_t cc[6] = {
                Arm64Emitter::COND_LT, Arm64Emitter::COND_LE, Arm64Emitter::COND_GT,
                Arm64Emitter::COND_GE, Arm64Emitter::COND_EQ, Arm64Emitter::COND_NE};
            em.load_r(Arm64Emitter::X9, a);
            em.cmp_imm(Arm64Emitter::X9, static_cast<int32_t>(b) - 128);
            relocs.push_back({em.bcond_placeholder(cc[op - OP_JLT_IMM]), target, true});
            break;
          }
          case OP_INC_JLT:
          case OP_INC_JLE: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X9, a);
            em.add_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<int32_t>(c) - 128);
            em.store_r(a, Arm64Emitter::X9);
            em.load_r(Arm64Emitter::X10, b);
            em.cmp_r(Arm64Emitter::X9, Arm64Emitter::X10);
            relocs.push_back({em.bcond_placeholder(op == OP_INC_JLT ? Arm64Emitter::COND_LT : Arm64Emitter::COND_LE), target, true});
            break;
          }
          case OP_ADD_REG_JLE: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, c);
            em.add_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            em.load_r(Arm64Emitter::X10, b);
            em.cmp_r(Arm64Emitter::X9, Arm64Emitter::X10);
            relocs.push_back({em.bcond_placeholder(Arm64Emitter::COND_LE), target, true});
            break;
          }
          case OP_NEW_I64_LIST:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, b);
            em.load_r(Arm64Emitter::X2, c);
            em.call_c_helper(reinterpret_cast<void*>(helper_new_i64_list));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_NEW_U8_LIST:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, b);
            em.mov_imm64(Arm64Emitter::X2, c);
            em.call_c_helper(reinterpret_cast<void*>(helper_new_u8_list));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_NEW_PTR_LIST:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, b);
            em.mov_imm64(Arm64Emitter::X2, 0);
            em.call_c_helper(reinterpret_cast<void*>(helper_new_i64_list));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_I64_GET:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.ldr_idx8(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_I64_SET:
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.load_r(Arm64Emitter::X11, c);
            em.str_idx8(Arm64Emitter::X11, Arm64Emitter::X9, Arm64Emitter::X10);
            break;
          case OP_U8_GET:
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.ldrb_idx(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_U8_SET:
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.load_r(Arm64Emitter::X11, c);
            em.strb_idx(Arm64Emitter::X11, Arm64Emitter::X9, Arm64Emitter::X10);
            break;
          case OP_U8_SET_IMM:
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.mov_imm64(Arm64Emitter::X11, c);
            em.strb_idx(Arm64Emitter::X11, Arm64Emitter::X9, Arm64Emitter::X10);
            break;
          case OP_I64_GET_JLT:
          case OP_I64_GET_JGT: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.ldr_idx8(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.load_r(Arm64Emitter::X10, c);
            em.cmp_r(Arm64Emitter::X9, Arm64Emitter::X10);
            relocs.push_back({em.bcond_placeholder(op == OP_I64_GET_JLT ? Arm64Emitter::COND_LT : Arm64Emitter::COND_GT), target, true});
            break;
          }
          case OP_U8_GET_JFALSE:
          case OP_U8_GET_JTRUE: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.ldrb_idx(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.cmp_imm(Arm64Emitter::X9, 0);
            relocs.push_back({em.bcond_placeholder(op == OP_U8_GET_JFALSE ? Arm64Emitter::COND_EQ : Arm64Emitter::COND_NE), target, true});
            break;
          }
          case OP_CALL_SELF_1:
            em.load_r(Arm64Emitter::X9, b);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(c * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), 0, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(c * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_CALL_SELF_2: {
            uint32_t stride = code[pc++];
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X10);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), 0, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SELF_3: {
            uint32_t w1 = code[pc++];
            uint32_t stride = w1 >> 8;
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.load_r(Arm64Emitter::X11, w1 & 0xFF);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X10);
            em.store_r(2, Arm64Emitter::X11);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), 0, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SUB_0: {
            uint32_t target = code[pc++];
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(b * 8));
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), target, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(b * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SUB_1: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X9, b);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(c * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), target, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(c * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SUB_2: {
            uint32_t w1 = code[pc++];
            uint32_t target = w1 & 0xFFFF;
            uint32_t stride = w1 >> 16;
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X10);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), target, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SUB_3: {
            uint32_t w1 = code[pc++];
            uint32_t target = w1 & 0xFFFF;
            uint32_t a2 = (w1 >> 16) & 0xFF;
            uint32_t stride = w1 >> 24;
            em.load_r(Arm64Emitter::X9, b);
            em.load_r(Arm64Emitter::X10, c);
            em.load_r(Arm64Emitter::X11, a2);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X10);
            em.store_r(2, Arm64Emitter::X11);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), target, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_SUB_N: {
            uint32_t target = code[pc++];
            uint32_t w2 = code[pc++];
            uint32_t w3 = code[pc++];
            uint32_t argc = b;
            uint32_t stride = c;
            for (uint32_t i = 0; i < argc && i < 8; i++) {
              uint32_t src_r = (i < 4) ? ((w2 >> (i * 8)) & 0xFF) : ((w3 >> ((i - 4) * 8)) & 0xFF);
              em.load_r(Arm64Emitter::X9, src_r);
              em.store_r(stride + i, Arm64Emitter::X9);
            }
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            relocs.push_back({em.bl_placeholder(), target, false});
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_BAILOUT: {
            size_t j = em.b_placeholder();
            em.patch_b26(j, bailout_idx);
            break;
          }
          case OP_NEW_OBJ:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.mov_imm64(Arm64Emitter::X1, b);
            em.mov_imm64(Arm64Emitter::X2, c);
            em.call_c_helper(reinterpret_cast<void*>(helper_new_obj));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_OBJ_GET:
            em.load_r(Arm64Emitter::X9, b);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X9, c * 8);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_OBJ_SET:
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, c);
            em.str_uoff64(Arm64Emitter::X10, Arm64Emitter::X9, b * 8);
            break;
          case OP_CALL_VIRT_0: {
            uint32_t stride = code[pc++];
            em.load_r(Arm64Emitter::X9, b); // obj
            em.ldur64(Arm64Emitter::X10, Arm64Emitter::X9, -8); // classId
            em.ldr_uoff32(Arm64Emitter::X11, Arm64Emitter::X21,
                          static_cast<uint32_t>(offsetof(VmState, vtable_stride)));
            em.mul_r(Arm64Emitter::X10, Arm64Emitter::X10, Arm64Emitter::X11);
            if (c != 0) em.add_imm(Arm64Emitter::X10, Arm64Emitter::X10, static_cast<int32_t>(c));
            em.ldr_idx8(Arm64Emitter::X12, Arm64Emitter::X22, Arm64Emitter::X10);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            em.blr(Arm64Emitter::X12);
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_VIRT_1: {
            uint32_t w1 = code[pc++];
            uint32_t vslot = w1 & 0xFFFF;
            uint32_t stride = w1 >> 16;
            em.load_r(Arm64Emitter::X9, b);  // obj
            em.load_r(Arm64Emitter::X1, c);  // arg0 (temp)
            em.ldur64(Arm64Emitter::X10, Arm64Emitter::X9, -8); // classId
            em.ldr_uoff32(Arm64Emitter::X11, Arm64Emitter::X21,
                          static_cast<uint32_t>(offsetof(VmState, vtable_stride)));
            em.mul_r(Arm64Emitter::X10, Arm64Emitter::X10, Arm64Emitter::X11);
            if (vslot != 0) em.add_imm(Arm64Emitter::X10, Arm64Emitter::X10, static_cast<int32_t>(vslot));
            em.ldr_idx8(Arm64Emitter::X12, Arm64Emitter::X22, Arm64Emitter::X10);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X1);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            em.blr(Arm64Emitter::X12);
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_CALL_VIRT_2: {
            uint32_t w1 = code[pc++];
            uint32_t a1 = w1 & 0xFF;
            uint32_t vslot = (w1 >> 8) & 0xFF;
            uint32_t stride = w1 >> 16;
            em.load_r(Arm64Emitter::X9, b);   // obj
            em.load_r(Arm64Emitter::X1, c);   // arg0
            em.load_r(Arm64Emitter::X2, a1);  // arg1
            em.ldur64(Arm64Emitter::X10, Arm64Emitter::X9, -8); // classId
            em.ldr_uoff32(Arm64Emitter::X11, Arm64Emitter::X21,
                          static_cast<uint32_t>(offsetof(VmState, vtable_stride)));
            em.mul_r(Arm64Emitter::X10, Arm64Emitter::X10, Arm64Emitter::X11);
            if (vslot != 0) em.add_imm(Arm64Emitter::X10, Arm64Emitter::X10, static_cast<int32_t>(vslot));
            em.ldr_idx8(Arm64Emitter::X12, Arm64Emitter::X22, Arm64Emitter::X10);
            em.add_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            em.store_r(0, Arm64Emitter::X9);
            em.store_r(1, Arm64Emitter::X1);
            em.store_r(2, Arm64Emitter::X2);
            em.stp_pre(Arm64Emitter::X30, Arm64Emitter::XZR, -16);
            em.blr(Arm64Emitter::X12);
            em.ldp_post(Arm64Emitter::X30, Arm64Emitter::XZR, 16);
            em.sub_imm(Arm64Emitter::X19, Arm64Emitter::X19, static_cast<int32_t>(stride * 8));
            if (a != 255) em.store_r(a, Arm64Emitter::X0);
            break;
          }
          case OP_VEC_NEW:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.mov_imm64(Arm64Emitter::X1, b);
            em.call_c_helper(reinterpret_cast<void*>(helper_vec_new));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_VEC_PUSH:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, a);
            em.load_r(Arm64Emitter::X2, b);
            em.call_c_helper(reinterpret_cast<void*>(helper_vec_push));
            emit_check_err();
            break;
          case OP_VEC_ADD_ALL:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, a);
            em.load_r(Arm64Emitter::X2, b);
            em.call_c_helper(reinterpret_cast<void*>(helper_vec_add_all));
            emit_check_err();
            break;
          case OP_VEC_LEN:
            em.load_r(Arm64Emitter::X9, b);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X9,
                          static_cast<uint32_t>(offsetof(Vec, len)));
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_VEC_GET:
            em.load_r(Arm64Emitter::X9, b);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X9,
                          static_cast<uint32_t>(offsetof(Vec, data)));
            em.load_r(Arm64Emitter::X10, c);
            em.ldr_idx8(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X10);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_VEC_SET:
            em.load_r(Arm64Emitter::X9, a);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X9,
                          static_cast<uint32_t>(offsetof(Vec, data)));
            em.load_r(Arm64Emitter::X10, b);
            em.load_r(Arm64Emitter::X11, c);
            em.str_idx8(Arm64Emitter::X11, Arm64Emitter::X9, Arm64Emitter::X10);
            break;
          case OP_OBJ_INC:
            em.load_r(Arm64Emitter::X10, a);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            em.add_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<int32_t>(c) - 128);
            em.str_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            break;
          case OP_OBJ_BINOP_IMM: {
            uint32_t imm32 = code[pc++];
            int32_t imm = static_cast<int32_t>(imm32);
            em.load_r(Arm64Emitter::X10, a);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            switch (c) {
              case BOP_ADD: em.add_imm(Arm64Emitter::X9, Arm64Emitter::X9, imm); break;
              case BOP_SUB: em.sub_imm(Arm64Emitter::X9, Arm64Emitter::X9, imm); break;
              case BOP_MUL:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.mul_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              case BOP_AND:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.and_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              case BOP_OR:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.orr_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              case BOP_XOR:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.eor_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              case BOP_SHL: em.lsl_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<uint32_t>(imm)); break;
              case BOP_SHR: em.asr_imm(Arm64Emitter::X9, Arm64Emitter::X9, static_cast<uint32_t>(imm)); break;
              case BOP_USHR:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.lsrv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              case BOP_TDIV:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.sdiv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11);
                break;
              default:
                em.mov_imm64(Arm64Emitter::X11, imm);
                em.sdiv_r(Arm64Emitter::X12, Arm64Emitter::X9, Arm64Emitter::X11);
                em.msub_r(Arm64Emitter::X9, Arm64Emitter::X12, Arm64Emitter::X11, Arm64Emitter::X9);
                break;
            }
            em.str_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            break;
          }
          case OP_OBJ_BINOP_REG: {
            uint32_t src = code[pc++];
            em.load_r(Arm64Emitter::X10, a);
            em.load_r(Arm64Emitter::X11, src);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            switch (c) {
              case BOP_ADD: em.add_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_SUB: em.sub_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_MUL: em.mul_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_AND: em.and_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_OR: em.orr_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_XOR: em.eor_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_SHL: em.lslv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_SHR: em.asrv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_USHR: em.lsrv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              case BOP_TDIV: em.sdiv_r(Arm64Emitter::X9, Arm64Emitter::X9, Arm64Emitter::X11); break;
              default:
                em.sdiv_r(Arm64Emitter::X12, Arm64Emitter::X9, Arm64Emitter::X11);
                em.msub_r(Arm64Emitter::X9, Arm64Emitter::X12, Arm64Emitter::X11, Arm64Emitter::X9);
                break;
            }
            em.str_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            break;
          }
          case OP_OBJGET_JEQ_IMM:
          case OP_OBJGET_JNE_IMM: {
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X10, a);
            em.ldr_uoff64(Arm64Emitter::X9, Arm64Emitter::X10, b * 8);
            em.cmp_imm(Arm64Emitter::X9, static_cast<int32_t>(c) - 128);
            relocs.push_back({em.bcond_placeholder(op == OP_OBJGET_JEQ_IMM ? Arm64Emitter::COND_EQ : Arm64Emitter::COND_NE), target, true});
            break;
          }
          case OP_LIST_LEN:
            em.load_r(Arm64Emitter::X9, b);
            em.ldur64(Arm64Emitter::X9, Arm64Emitter::X9, -8);
            em.store_r(a, Arm64Emitter::X9);
            break;
          case OP_LIST_COPY:
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, b);
            em.call_c_helper(reinterpret_cast<void*>(helper_list_copy));
            emit_check_err();
            em.store_r(a, Arm64Emitter::X0);
            break;
          case OP_CLASSID_JEQ: {
            uint32_t class_id = code[pc++];
            uint32_t target = code[pc++];
            em.load_r(Arm64Emitter::X10, a);
            em.ldur64(Arm64Emitter::X9, Arm64Emitter::X10, -8);
            em.cmp_imm(Arm64Emitter::X9, static_cast<int32_t>(class_id));
            relocs.push_back({em.bcond_placeholder(Arm64Emitter::COND_EQ), target, true});
            break;
          }
          case OP_LIST_SET_LEN:
            em.load_r(Arm64Emitter::X9, a);
            em.load_r(Arm64Emitter::X10, b);
            em.stur64(Arm64Emitter::X10, Arm64Emitter::X9, -8);
            break;
          case OP_I64_SORT:
            em.load_r(Arm64Emitter::X0, a);
            em.mov_imm64(Arm64Emitter::X1, b);
            em.call_c_helper(reinterpret_cast<void*>(helper_i64_sort));
            break;
          case OP_I64_SORT_CMP: {
            uint32_t target = code[pc++];
            em.mov_r(Arm64Emitter::X0, Arm64Emitter::X21);
            em.load_r(Arm64Emitter::X1, a);
            em.add_imm(Arm64Emitter::X2, Arm64Emitter::X19, static_cast<int32_t>(b * 8));
            em.mov_r(Arm64Emitter::X3, Arm64Emitter::X20);
            em.mov_r(4, Arm64Emitter::X22); // X4 = jit_vtable
            size_t adr_idx = em.adr_placeholder(5); // X5 = cmp_fn stub
            cmp_stubs.push_back({adr_idx, target});
            em.call_c_helper(reinterpret_cast<void*>(helper_i64_sort_cmp_jit));
            emit_check_err();
            break;
          }
          default:
            ok = false;
            break;
        }
      }

      if (!ok) {
        e.state.store(2, std::memory_order_release);
        return &e;
      }

      // Emit C-callable JitEntryFn stubs for OP_I64_SORT_CMP comparators.
      for (const Arm64CmpStubReloc& cs : cmp_stubs) {
        size_t stub_idx = em.pos();
        em.patch_adr(cs.adr_idx, stub_idx);
        em.stp_pre(Arm64Emitter::X29, Arm64Emitter::X30, -16);
        em.stp_pre(Arm64Emitter::X19, Arm64Emitter::X20, -16);
        em.stp_pre(Arm64Emitter::X21, Arm64Emitter::X22, -16);
        em.mov_r(Arm64Emitter::X19, Arm64Emitter::X0);
        em.mov_r(Arm64Emitter::X20, Arm64Emitter::X1);
        em.mov_r(Arm64Emitter::X21, Arm64Emitter::X2);
        em.mov_r(Arm64Emitter::X22, Arm64Emitter::X3);
        relocs.push_back({em.bl_placeholder(), cs.target_bc_pc, false});
        em.ldp_post(Arm64Emitter::X21, Arm64Emitter::X22, 16);
        em.ldp_post(Arm64Emitter::X19, Arm64Emitter::X20, 16);
        em.ldp_post(Arm64Emitter::X29, Arm64Emitter::X30, 16);
        em.ret();
      }

      // Patch all relative branches & calls.
      for (const Arm64Reloc& r : relocs) {
        if (r.target_bc_pc >= static_cast<uint32_t>(code_len)) {
          e.state.store(2, std::memory_order_release);
          return &e;
        }
        size_t target_idx = pc_to_idx[r.target_bc_pc];
        if (r.is_cond) {
          em.patch_b19(r.patch_idx, target_idx);
        } else {
          em.patch_b26(r.patch_idx, target_idx);
        }
      }

      size_t byte_len = em.code.size() * sizeof(uint32_t);
      size_t sz = (byte_len + 4095) & ~size_t(4095);
#if defined(__APPLE__) && TARGET_OS_OSX
      void* mem = mmap(nullptr, sz, PROT_READ | PROT_WRITE | PROT_EXEC,
                       MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT, -1, 0);
      if (mem == MAP_FAILED) {
        e.state.store(2, std::memory_order_release);
        return &e;
      }
      pthread_jit_write_protect_np(0);
      std::memcpy(mem, em.code.data(), byte_len);
      pthread_jit_write_protect_np(1);
      sys_icache_invalidate(mem, byte_len);
#else
      void* mem = mmap(nullptr, sz, PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
      if (mem == MAP_FAILED) {
        e.state.store(2, std::memory_order_release);
        return &e;
      }
      std::memcpy(mem, em.code.data(), byte_len);
      if (mprotect(mem, sz, PROT_READ | PROT_EXEC) != 0) {
        munmap(mem, sz);
        e.state.store(2, std::memory_order_release);
        return &e;
      }
      __builtin___clear_cache(static_cast<char*>(mem), static_cast<char*>(mem) + byte_len);
#endif

      void** jvt = nullptr;
      if (vtable && vtable_len > 0) {
        jvt = static_cast<void**>(std::malloc(static_cast<size_t>(vtable_len) * sizeof(void*)));
        auto* base = static_cast<uint8_t*>(mem);
        for (int32_t i = 0; i < vtable_len; i++) {
          uint32_t bc = vtable[i];
          jvt[i] = (bc < static_cast<uint32_t>(code_len)) ? (base + pc_to_idx[bc] * 4) : nullptr;
        }
      }

      e.fn = reinterpret_cast<JitEntryFn>(mem);
      e.jit_vtable = jvt;
      e.mmap_size = sz;
      e.failed = false;
      e.state.store(1, std::memory_order_release);
      return &e;
    }
  return nullptr;
}
#endif // D4RT_HAS_X64_JIT / D4RT_HAS_ARM64_JIT
#endif // D4RT_HAS_X64_JIT || D4RT_HAS_ARM64_JIT

static int64_t vm_run(
    const uint32_t* code,
    const int64_t* consts,
    const uint32_t* vtable,
    int32_t vtable_stride,
    int32_t vtable_len,
    int32_t* out_error) {
  if (!g_arena) g_arena = static_cast<uint8_t*>(std::malloc(kArenaSize));
  VmState vm{code, g_frames, 0, 0, g_arena, 0, kArenaSize, vtable, vtable_stride, 0, nullptr, nullptr};

#if D4RT_HAS_X64_JIT || D4RT_HAS_ARM64_JIT
  // Code allocated via `d4rt_vm_alloc_code` stores a magic + word length right before `code`.
  if (is_jit_enabled() && code[-2] == 0xD470C0DEu) {
    int32_t code_len = static_cast<int32_t>(code[-1]);
    JitCacheEntry* ce = jit_compile_or_get(code, code_len, vtable, vtable_stride, vtable_len);
    if (ce && !ce->failed && ce->fn) {
      int64_t res = ce->fn(g_regs, consts, &vm, ce->jit_vtable);
      if (out_error) *out_error = vm.error;
      return res;
    }
  }
#else
  (void)vtable_len;
#endif

  const uint32_t* pc = code;
  uint32_t ins = *pc++;
  int64_t res = kDispatch[ins & 0xFF](ins, pc, g_regs, consts, &vm, kDispatch);
  if (out_error) *out_error = vm.error;
  return res;
}

} // namespace

#if defined(__GNUC__) || defined(__clang__)
#define D4RT_EXPORT __attribute__((visibility("default"), used))
#else
#define D4RT_EXPORT
#endif

extern "C" {

D4RT_EXPORT uint32_t* d4rt_vm_alloc_code(int32_t word_count) {
  size_t n = static_cast<size_t>(word_count < 1 ? 1 : word_count);
  auto* raw = static_cast<uint32_t*>(std::malloc((n + 2) * sizeof(uint32_t)));
  if (!raw) return nullptr;
  raw[0] = 0xD470C0DEu;
  raw[1] = static_cast<uint32_t>(word_count);
  return raw + 2;
}

D4RT_EXPORT int64_t d4rt_vm_exec0(const uint32_t* code, const int64_t* consts, int32_t* out_error) {
  return vm_run(code, consts, nullptr, 0, 0, out_error);
}

D4RT_EXPORT int64_t d4rt_vm_exec1(const uint32_t* code, const int64_t* consts, int64_t a0, int32_t* out_error) {
  g_regs[0] = a0;
  return vm_run(code, consts, nullptr, 0, 0, out_error);
}

D4RT_EXPORT int64_t d4rt_vm_exec2(const uint32_t* code, const int64_t* consts, int64_t a0, int64_t a1, int32_t* out_error) {
  g_regs[0] = a0;
  g_regs[1] = a1;
  return vm_run(code, consts, nullptr, 0, 0, out_error);
}

D4RT_EXPORT int64_t d4rt_vm_exec3(const uint32_t* code, const int64_t* consts, int64_t a0, int64_t a1, int64_t a2, int32_t* out_error) {
  g_regs[0] = a0;
  g_regs[1] = a1;
  g_regs[2] = a2;
  return vm_run(code, consts, nullptr, 0, 0, out_error);
}

D4RT_EXPORT int64_t d4rt_vm_exec_vtable(
    const uint32_t* code,
    const int64_t* consts,
    const uint32_t* vtable,
    int32_t vtable_stride,
    int32_t vtable_len,
    int64_t a0,
    int32_t* out_error) {
  g_regs[0] = a0;
  return vm_run(code, consts, vtable, vtable_stride, vtable_len, out_error);
}

// Two-arg vtable entry: g_regs[0] = a0, g_regs[1] = a1 (module entry points
// marshaling a `this` List<int> field pass data ptr + length in reg 0/1).
D4RT_EXPORT int64_t d4rt_vm_exec_vtable2(
    const uint32_t* code,
    const int64_t* consts,
    const uint32_t* vtable,
    int32_t vtable_stride,
    int32_t vtable_len,
    int64_t a0,
    int64_t a1,
    int32_t* out_error) {
  g_regs[0] = a0;
  g_regs[1] = a1;
  return vm_run(code, consts, vtable, vtable_stride, vtable_len, out_error);
}

// Wraps an input int64_t buffer as a Vec* in regs[0], runs `code`, and writes
// the returned Vec*'s data pointer into `out_data[0]` and len into `out_len[0]`.
D4RT_EXPORT int64_t d4rt_vm_exec_vec1(
    const uint32_t* code,
    const int64_t* consts,
    int64_t* in_data,
    int64_t in_len,
    int64_t* out_data_ptr,
    int64_t* out_len,
    int32_t* out_error) {
  Vec in_vec{in_data, in_len, in_len};
  g_regs[0] = reinterpret_cast<intptr_t>(&in_vec);
  int64_t res = vm_run(code, consts, nullptr, 0, 0, out_error);
  if (out_error && *out_error != 0) return 0;
  auto* rv = reinterpret_cast<const Vec*>(static_cast<intptr_t>(res));
  if (rv) {
    *out_data_ptr = reinterpret_cast<intptr_t>(rv->data);
    *out_len = rv->len;
  }
  return res;
}

D4RT_EXPORT void* d4rt_vm_malloc(int64_t bytes) {
  return std::malloc(static_cast<size_t>(bytes));
}

D4RT_EXPORT void d4rt_vm_free(void* ptr) {
  std::free(ptr);
}

D4RT_EXPORT int64_t d4rt_vm_read_reg(int32_t idx) {
  return g_regs[idx];
}

} // extern "C"
