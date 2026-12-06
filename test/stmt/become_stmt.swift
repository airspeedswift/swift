// RUN: %target-swift-emit-sil -verify -disable-availability-checking -enable-experimental-feature BecomeStatements %s

// REQUIRES: swift_feature_BecomeStatements

// A trivial guaranteed tail call is accepted.
func ping(_ n: Int) -> Int {
  if n == 0 { return 0 }
  become pong(n - 1)
}
func pong(_ n: Int) -> Int {
  if n == 0 { return 0 }
  become ping(n - 1)
}

// A trivial value read into a local before the call does not block the tail
// call: its (no-op) storage teardown is scheduled before the call.
func trivialLocal(_ n: Int) -> Int {
  let d = n &+ 1
  let _ = d
  become pong(n)
}

// Dispatch through a fixed table of thin function pointers is a tail call: the
// looked-up function pointer is trivial, so the table access leaves nothing to
// tear down after the call.
typealias Handler = @convention(thin) (Int) -> Int
let table: InlineArray<1, Handler> = [pong]
func dispatch(_ n: Int) -> Int {
  become table[0](n)
}

// 'inout' forwarding is allowed, including of noncopyable values.
struct NC: ~Copyable { var i: Int }
func stepNC(_ c: inout NC, _ budget: Int) -> Int {
  if budget == 0 { return c.i }
  c.i += 1
  become stepNC(&c, budget - 1)
}

// A 'Void'-returning tail call is accepted (the call forwards no results).
func voidLeaf(_ n: Int) {}
func voidTail(_ n: Int) {
  if n == 0 { return }
  become voidLeaf(n - 1)
}

// 'become' requires a call expression.
func notACall(_ n: Int) -> Int {
  become n // expected-error {{'become' requires a function or method call}}
}

// A local the call does not use ends its lifetime before the call, as it
// would on a 'return', so it does not block the tail call.
class C {}
func liveValueAfterCall(_ n: Int) -> Int {
  let c = C()
  _ = c
  become pong(n)
}

// Forwarding a 'consuming' parameter hands its ownership to the callee.
func takeC(_ c: consuming C) -> Int { return 0 }
func forwardConsumingClass(_ c: consuming C) -> Int {
  become takeC(c)
}
