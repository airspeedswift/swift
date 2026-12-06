// RUN: %empty-directory(%t)
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -o %t/a.out %s
// RUN: %target-codesign %t/a.out
// RUN: %target-run %t/a.out | %FileCheck %s

// The guaranteed tail call survives optimization: the optimizer does not
// inline a function that makes one into a caller, where the call would no
// longer be in tail position.
// RUN: %target-swiftc_driver -O -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -o %t/a.out.opt %s
// RUN: %target-codesign %t/a.out.opt
// RUN: %target-run %t/a.out.opt | %FileCheck %s

// REQUIRES: executable_test
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64
// UNSUPPORTED: OS=windows-msvc

// A mutually-recursive chain of guaranteed tail calls must run in O(1) stack:
// without guaranteed TCO this would overflow long before 100 million frames.
func ping(_ n: Int) -> Int {
  if n == 0 { return 0 }
  become pong(n - 1)
}
func pong(_ n: Int) -> Int {
  if n == 0 { return 0 }
  become ping(n - 1)
}

// CHECK: 0
print(ping(100_000_000))
