// RUN: %empty-directory(%t)
// RUN: %target-build-swift -Onone -enable-experimental-feature BecomeStatements %s -o %t/a.onone
// RUN: %target-codesign %t/a.onone
// RUN: %target-run %t/a.onone | %FileCheck %s
// RUN: %target-build-swift -O -enable-experimental-feature BecomeStatements %s -o %t/a.opt
// RUN: %target-codesign %t/a.opt
// RUN: %target-run %t/a.opt | %FileCheck %s
// RUN: %target-build-swift -Osize -enable-experimental-feature BecomeStatements %s -o %t/a.osize
// RUN: %target-codesign %t/a.osize
// RUN: %target-run %t/a.osize | %FileCheck %s

// REQUIRES: executable_test
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64

// 1. Closure-compiled interpreter ('@callingConvention(tail)') with heap-allocated
//    captured operands: runs in constant stack space with balanced refcounts.
var liveOperands = 0
final class Operand {
  let k: Int
  init(_ k: Int) {
    self.k = k
    liveOperands += 1
  }
  deinit {
    liveOperands -= 1
  }
}

final class Program {
  var code: [Inst] = []
}
typealias Inst = @callingConvention(tail) (_ prog: Program, _ pc: Int, _ acc: Int, _ counter: Int) -> Int

func makeAdd(_ k: Int) -> Inst {
  let op = Operand(k)
  return { prog, pc, acc, counter in
    become prog.code[pc + 1](prog, pc + 1, acc &+ op.k, counter)
  }
}

func makeLoop(to target: Int) -> Inst {
  let op = Operand(target)
  return { prog, pc, acc, counter in
    let next = counter &- 1 != 0 ? op.k : pc + 1
    become prog.code[next](prog, next, acc, counter &- 1)
  }
}

func makeHalt() -> Inst {
  { _, _, acc, _ in acc }
}

func runClosureCompiled() {
  let prog = Program()
  prog.code = [makeAdd(1), makeAdd(2), makeLoop(to: 0), makeHalt()]
  precondition(liveOperands == 3)
  let result = prog.code[0](prog, 0, 0, 2_000_000)
  precondition(liveOperands == 3)
  prog.code = []
  precondition(liveOperands == 0)
  print(result)
}

// 2. Mutual thin <-> thick-closure table dispatch ('@callingConvention(tail)').
typealias TailHandler = @callingConvention(tail) (Int, Int) -> Int
let tailTable: [TailHandler] = [tailStep, tailDone]

@callingConvention(tail) @inline(never)
func tailDispatch(_ n: Int, _ acc: Int) -> Int {
  become tailTable[n == 0 ? 1 : 0](n, acc)
}
@callingConvention(tail) @inline(never)
func tailStep(_ n: Int, _ acc: Int) -> Int {
  become tailDispatch(n &- 1, acc &+ 1)
}
@callingConvention(tail) @inline(never)
func tailDone(_ n: Int, _ acc: Int) -> Int { acc }

// 3. Ten-argument '@callingConvention(preserveNone)' dispatch table.
typealias PNHandler =
    @callingConvention(preserveNone) @convention(thin)
    (Int, Int, Int, Int, Int, Int, Int, Int, Int, Int) -> Int

let pnTable: [PNHandler] = [pnStep, pnDone]

@callingConvention(preserveNone) @inline(never)
func pnStep(
  _ n: Int, _ acc: Int, _ a: Int, _ b: Int, _ c: Int,
  _ d: Int, _ e: Int, _ f: Int, _ g: Int, _ h: Int
) -> Int {
  become pnTable[n == 1 ? 1 : 0](n &- 1, acc &+ h, a, b, c, d, e, f, g, h)
}

@callingConvention(preserveNone) @inline(never)
func pnDone(
  _ n: Int, _ acc: Int, _ a: Int, _ b: Int, _ c: Int,
  _ d: Int, _ e: Int, _ f: Int, _ g: Int, _ h: Int
) -> Int { acc }

// 4. Closure-compiled interpreter using '@callingConvention(preserveNone)' and
//    an immutable 'let code: [PNInst]' property, verifying that every captured
//    Token is deinitialized once the Program is dropped (no leaked retains).
final class Token {
  static var freed = 0
  deinit { Token.freed += 1 }
}

final class PNProgram {
  let code: [PNInst]
  init(_ code: [PNInst]) { self.code = code }
}
typealias PNInst = @callingConvention(preserveNone) (PNProgram, Int, Int, Int) -> Int

func makePNAdd(_ k: Int) -> PNInst {
  let t = Token()
  return { prog, pc, acc, counter in
    _ = t
    become prog.code[pc + 1](prog, pc + 1, acc &+ k, counter)
  }
}
func makePNLoop(to target: Int) -> PNInst {
  let t = Token()
  return { prog, pc, acc, counter in
    _ = t
    let next = counter &- 1 != 0 ? target : pc + 1
    become prog.code[next](prog, next, acc, counter &- 1)
  }
}
func makePNHalt() -> PNInst {
  let t = Token()
  return { _, _, acc, _ in _ = t; return acc }
}

// Also verify ContiguousArray, UnsafePointer, and Span closure dispatch + deinit.
final class ContigProgram {
  let code: ContiguousArray<ContigInst>
  init(_ code: ContiguousArray<ContigInst>) { self.code = code }
}
typealias ContigInst = @callingConvention(preserveNone) (ContigProgram, Int, Int, Int) -> Int

func makeContigAdd(_ k: Int) -> ContigInst {
  let t = Token()
  return { prog, pc, acc, counter in
    _ = t
    become prog.code[pc + 1](prog, pc + 1, acc &+ k, counter)
  }
}
func makeContigLoop(to target: Int) -> ContigInst {
  let t = Token()
  return { prog, pc, acc, counter in
    _ = t
    let next = counter &- 1 != 0 ? target : pc + 1
    become prog.code[next](prog, next, acc, counter &- 1)
  }
}
func makeContigHalt() -> ContigInst {
  let t = Token()
  return { _, _, acc, _ in _ = t; return acc }
}

struct CodePtr { let base: UnsafePointer<PtrInst> }
typealias PtrInst = @callingConvention(preserveNone) (CodePtr, Int, Int, Int) -> Int
func makePtrAdd(_ k: Int) -> PtrInst {
  let t = Token()
  return { code, pc, acc, counter in
    _ = t
    become code.base[pc + 1](code, pc + 1, acc &+ k, counter)
  }
}
func makePtrHalt() -> PtrInst {
  let t = Token()
  return { _, _, acc, _ in _ = t; return acc }
}

typealias SpanLeaf = @callingConvention(preserveNone) (Int, Int) -> Int
@callingConvention(preserveNone) @inline(never)
func dispatchSpan(_ s: Span<SpanLeaf>, _ idx: Int, _ acc: Int) -> Int {
  become s[idx](idx, acc)
}

func runPNClosureCompiled() {
  Token.freed = 0
  do {
    let prog = PNProgram([makePNAdd(1), makePNAdd(3), makePNLoop(to: 0), makePNHalt()])
    print(prog.code[0](prog, 0, 0, 1_000_000))
  }
  precondition(Token.freed == 4, "expected 4 tokens freed, got \(Token.freed)")

  Token.freed = 0
  do {
    let cprog = ContigProgram([makeContigAdd(1), makeContigAdd(2), makeContigLoop(to: 0), makeContigHalt()])
    precondition(cprog.code[0](cprog, 0, 0, 1000) == 3000)
  }
  precondition(Token.freed == 4, "expected 4 ContiguousArray tokens freed, got \(Token.freed)")

  Token.freed = 0
  do {
    let arr: ContiguousArray<PtrInst> = [makePtrAdd(7), makePtrHalt()]
    arr.withUnsafeBufferPointer { buf in
      let cp = CodePtr(base: buf.baseAddress!)
      precondition(cp.base[0](cp, 0, 0, 1) == 7)
    }
  }
  precondition(Token.freed == 2, "expected 2 UnsafePointer tokens freed, got \(Token.freed)")

  if #available(SwiftStdlib 6.2, *) {
    Token.freed = 0
    do {
      let t = Token()
      let arr: [SpanLeaf] = [{ i, acc in _ = t; return i &+ acc }]
      precondition(dispatchSpan(arr.span, 0, 99) == 99)
    }
    precondition(Token.freed == 1, "expected 1 Span token freed, got \(Token.freed)")
  }
}

// CHECK: 6000000
runClosureCompiled()
// CHECK-NEXT: 2000000
print(tailDispatch(2_000_000, 0))
// CHECK-NEXT: 8000000
print(pnTable[0](1_000_000, 0, 1, 2, 3, 4, 5, 6, 7, 8))
// CHECK-NEXT: 4000000
runPNClosureCompiled()
