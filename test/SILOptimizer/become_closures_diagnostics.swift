// RUN: %target-swift-frontend -emit-sil -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-sil -O -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-sil -Osize -verify -enable-experimental-feature BecomeStatements %s -o /dev/null

// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64

// Every 'become' to a closure whose context is not kept alive by an outliving
// parameter or immutable global is diagnosed at -Onone, -O, and -Osize.

final class Box { let x = 1 }
final class Program { var code: [Inst] = [] }
typealias Inst = @callingConvention(tail) (Program, Int) -> Int
typealias TailFn = @callingConvention(tail) (Int) -> Int

@callingConvention(tail)
func localClosure(_ n: Int) -> Int {
  let b = Box()
  let f: TailFn = { m in b.x &+ m }
  become f(n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

@callingConvention(tail)
func localProgram(_ n: Int) -> Int {
  let p = Program()
  become p.code[0](p, n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

@callingConvention(tail)
func mutatedCode(_ p: Program, _ n: Int) -> Int {
  let f = p.code[0]
  p.code = []
  become f(p, n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

@available(SwiftStdlib 6.2, *)
@callingConvention(tail)
func localSpan(_ n: Int) -> Int {
  let b = Box()
  let arr: [TailFn] = [{ m in b.x &+ m }]
  let s = arr.span
  become s[0](n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

var mutableTable: [TailFn] = []
@callingConvention(tail)
func fromMutableGlobal(_ n: Int) -> Int {
  become mutableTable[0](n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

// Calling conventions must match between caller and callee.
func defaultCallerToTailClosure(_ f: TailFn, _ n: Int) -> Int {
  become f(n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the callee has a different calling convention from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same parameter types, result type, generic signature and kind of function as the caller}}
}

@callingConvention(tail)
func tailCallerToDefault(_ n: Int) -> Int {
  become defaultCallee(n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the callee has a different calling convention from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same parameter types, result type, generic signature and kind of function as the caller}}
}
func defaultCallee(_ n: Int) -> Int { n }


