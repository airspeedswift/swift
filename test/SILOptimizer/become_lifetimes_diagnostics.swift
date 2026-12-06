// RUN: %target-swift-frontend -emit-sil -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-sil -O -verify -enable-experimental-feature BecomeStatements %s -o /dev/null

// REQUIRES: swift_feature_BecomeStatements

// A call that needs something from the caller's frame to outlive it, or code
// that would have to run after it, cannot be a guaranteed tail call. The same
// diagnostics are produced at every optimization level.

final class C { var x = 0 }

func takeInt(_ n: Int) -> Int { n }
func takeC(_ c: C) -> Int { 0 }
func takeInoutInt(_ n: inout Int) -> Int { 0 }

// A local passed to a borrowing parameter.
func localToBorrowed(_ c0: C) -> Int {
  let c = C()
  become takeC(c)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

// A local variable passed 'inout'.
func localInout(_ n: inout Int) -> Int {
  var k = n
  become takeInoutInt(&k)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call borrows a value that the caller owns}}
  // expected-note@-2 {{pass the value to a 'consuming' parameter so that the callee owns it}}
}

// A stored property of a class instance is accessed with a dynamic
// exclusivity check, which runs when the access ends.
func classFieldInout(_ n: inout Int) -> Int {
  let c = C()
  become takeInoutInt(&c.x)
  // expected-error@-1 {{'become' cannot guarantee a tail call because code must run after the call returns}}
  // expected-note@-2 {{a 'defer' block or the end of a dynamically enforced access cannot run after a tail call}}
}

func withDefer(_ n: Int) -> Int {
  defer { _ = takeInt(n) }
  become takeInt(n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because code must run after the call returns}}
  // expected-note@-2 {{a 'defer' block or the end of a dynamically enforced access cannot run after a tail call}}
}

// A global passed 'inout' is checked for exclusivity when the access ends.
var global = 0
func dynamicAccess(_ n: inout Int) -> Int {
  become takeInoutInt(&global)
  // expected-error@-1 {{'become' cannot guarantee a tail call because code must run after the call returns}}
  // expected-note@-2 {{a 'defer' block or the end of a dynamically enforced access cannot run after a tail call}}
}

// Forwarding the caller's own 'inout' parameter needs nothing after the call.
func staticAccess(_ n: inout Int) -> Int {
  become takeInoutInt(&n)
}
