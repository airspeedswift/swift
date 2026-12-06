// RUN: %target-swift-frontend -emit-ir -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-ir -O -verify -enable-experimental-feature BecomeStatements %s -o /dev/null
// RUN: %target-swift-frontend -emit-ir -enable-experimental-feature BecomeStatements -D FORWARD_ONLY %s | %FileCheck %s

// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CODEGENERATOR=AArch64 || CODEGENERATOR=X86

// A struct too large for registers is passed indirectly, through memory. A
// tail call can forward the caller's own parameter of that type, but not a
// value the caller builds in its own frame, which the callee would overwrite.

public struct Large { public var a, b, c, d, e, f: Int }

// CHECK-LABEL: define {{.*}} @"$s19become_large_struct7forwardySiAA5LargeV_SitF"(
// CHECK:       musttail call swiftcc i64 @"$s19become_large_struct6targetySiAA5LargeV_SitF"(ptr
public func forward(_ s: Large, _ n: Int) -> Int {
  become target(s, n)
}

@inline(never)
public func target(_ s: Large, _ n: Int) -> Int { s.a &+ n }

#if !FORWARD_ONLY
public func build(_ s: Large, _ n: Int) -> Int {
  become target(Large(a: n, b: s.b, c: s.c, d: s.d, e: s.e, f: s.f), n)
  // expected-error@-1 {{'become' cannot guarantee a tail call because the call passes a value in the caller's stack frame}}
  // expected-note@-2 {{a large value is passed indirectly; a tail call can only forward one of the caller's own parameters of that type}}
}
#endif
