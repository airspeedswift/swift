// RUN: %empty-directory(%t)
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -o %t/a.out %s
// RUN: %target-codesign %t/a.out
// RUN: %target-run %t/a.out | %FileCheck %s
// RUN: %target-swiftc_driver -O -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -o %t/a.out.opt %s
// RUN: %target-codesign %t/a.out.opt
// RUN: %target-run %t/a.out.opt | %FileCheck %s

// REQUIRES: executable_test
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64
// UNSUPPORTED: OS=windows-msvc

// Handing an owned reference to the callee, and destroying a local the call
// does not use, both happen before the jump: a mutually recursive chain that
// carries a class instance runs in O(1) stack and frees each local once.

final class Counter {
  var n: Int
  init(_ n: Int) { self.n = n }
}

final class Tracked {
  static var live = 0
  init() { Tracked.live += 1 }
  deinit { Tracked.live -= 1 }
}

typealias Step = @convention(thin) (consuming Counter) -> Int

func even(_ c: consuming Counter) -> Int {
  if c.n == 0 { return 1 }
  let scratch = Tracked()   // destroyed before the tail call
  _ = scratch
  c.n -= 1
  become odd(c)
}

func odd(_ c: consuming Counter) -> Int {
  if c.n == 0 { return 0 }
  c.n -= 1
  become steps[0](c)
}

let steps: [Step] = [even]

// CHECK: 1
print(even(Counter(10_000_000)))
// CHECK-NEXT: live: 0
print("live: \(Tracked.live)")
