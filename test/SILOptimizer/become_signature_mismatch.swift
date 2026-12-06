// RUN: %target-swift-frontend -emit-sil -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-sil -O -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-sil -Osize -verify -enable-experimental-feature BecomeStatements %s -o /dev/null

// REQUIRES: swift_feature_BecomeStatements

// A tail call's callee must receive its arguments where the caller received
// its own: the same kind of function, generic signature and parameter types.
// A mismatch is diagnosed the same way at every optimization level.

func two(_ a: Int, _ b: Int) -> Int { return a &+ b }

func fewerParameters(_ a: Int) -> Int {
  become two(a, a)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the callee takes different parameters from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same parameter types, result type, generic signature and kind of function as the caller}}
}

func unsignedCallee(_ a: UInt) -> Int { 0 }
func differentParameterType(_ a: Int) -> Int {
  become unsignedCallee(UInt(bitPattern: a))
  // expected-error@-1 {{the callee takes different parameters from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same}}
}

// A generic callee takes its type metadata as an extra parameter.
func generic<T>(_ n: Int, _ t: T.Type) -> Int { return n }
func callsGeneric(_ a: Int, _ b: Int) -> Int {
  become generic(a, Int.self)
  // expected-error@-1 {{the callee has a different generic signature from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same}}
}

// A closure value takes its context as an extra parameter, including when
// loaded through a reabstraction thunk from a generic container.
let closure: (Int) -> Int = { $0 }
func callsClosure(_ a: Int) -> Int {
  become closure(a)
  // expected-error@-1 {{the callee is a different kind of function from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same}}
  // expected-note@-3 {{mark the function and closure type '@callingConvention(tail)'}}
}

let closureTable: [(Int, Int) -> Int] = [two]
func callsClosureTable(_ n: Int, _ acc: Int) -> Int {
  become closureTable[n == 0 ? 0 : 0](n, acc)
  // expected-error@-1 {{the callee is a different kind of function from the caller}}
  // expected-note@-2 {{a tail call's callee must have the same}}
  // expected-note@-3 {{mark the function and closure type '@callingConvention(tail)'}}
}

// A method's 'self' parameter is passed in the callee-saved swiftself register,
// so tail calling a method on a different instance cannot replace 'self'.
final class LinkedNode {
  let next: LinkedNode?
  init(_ next: LinkedNode?) { self.next = next }
  func walk(_ n: Int) -> Int {
    if let next {
      become next.walk(n)
      // expected-error@-1 {{the callee is a method call on a different instance from 'self'}}
      // expected-note@-2 {{a tail call's callee must have the same}}
    }
    return n
  }
}

// A method takes 'self'; a free function does not.
struct S {
  var n: Int
  func method(_ a: Int) -> Int { a &+ n }
}
func free(_ a: Int) -> Int { a }
extension S {
  func toFree(_ a: Int) -> Int {
    become free(a)
    // expected-error@-1 {{the callee is a different kind of function from the caller}}
    // expected-note@-2 {{a tail call's callee must have the same}}
  }
}

// A class reference is passed the same way whatever its class, so an
// override can tail call a method of its base class.
class Base {
  func run(_ n: Int) -> Int { n }
}
final class Derived: Base {
  func step(_ n: Int) -> Int {
    become run(n)
  }
}

// Same signatures: accepted. Parameter ownership need not match.
final class C {}
func consumesC(_ c: consuming C, _ n: Int) -> Int { n }
func borrowsC(_ c: C, _ n: Int) -> Int {
  become consumesC(c, n)
}
func same(_ a: Int) -> Int { return a }
func callsSame(_ a: Int) -> Int {
  become same(a)
}
extension S {
  func toMethod(_ a: Int) -> Int {
    become method(a)
  }
}
func genericSame<T>(_ t: T, _ n: Int) -> Int { n }
func callsGenericSame<U>(_ u: U, _ n: Int) -> Int {
  become genericSame(u, n)
}
