// RUN: %empty-directory(%t)
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -Onone -o %t/a.out %s
// RUN: %target-codesign %t/a.out
// RUN: %target-run %t/a.out | %FileCheck %s
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -O -o %t/a.out.O %s
// RUN: %target-codesign %t/a.out.O
// RUN: %target-run %t/a.out.O | %FileCheck %s
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -Osize -o %t/a.out.Osize %s
// RUN: %target-codesign %t/a.out.Osize
// RUN: %target-run %t/a.out.Osize | %FileCheck %s
// RUN: %target-swiftc_driver -Xfrontend -enable-experimental-feature -Xfrontend BecomeStatements -O -g -o %t/a.out.Og %s
// RUN: %target-codesign %t/a.out.Og
// RUN: %target-run %t/a.out.Og | %FileCheck %s
// RUN: %target-swift-frontend -enable-experimental-feature BecomeStatements -O -sil-verify-all -emit-ir %s -o /dev/null

// REQUIRES: executable_test
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64
// UNSUPPORTED: OS=windows-msvc

// Guaranteed tail calls between methods, between generic functions, through a
// class's vtable, with arguments passed on the stack and with large structs:
// each chain is ten million calls deep and runs in constant stack at -Onone,
// -O and -Osize, and with debug info.

struct Walker {
  var stride: Int

  func even(_ n: Int, _ acc: Int) -> Int {
    if n == 0 { return acc }
    become odd(n - 1, acc &+ stride)
  }

  func odd(_ n: Int, _ acc: Int) -> Int {
    if n == 0 { return acc }
    become even(n - 1, acc)
  }
}

final class Machine {
  var steps = 0

  func run(_ n: Int) -> Int {
    if n == 0 { return steps }
    steps += 1
    become self.step(n - 1)
  }

  func step(_ n: Int) -> Int {
    become run(n)
  }
}

protocol Tick { func tick() -> Int }
struct One: Tick { func tick() -> Int { 1 } }

func genericEven<T: Tick>(_ t: T, _ n: Int, _ acc: Int) -> Int {
  if n == 0 { return acc }
  become genericOdd(t, n - 1, acc &+ t.tick())
}

func genericOdd<T: Tick>(_ t: T, _ n: Int, _ acc: Int) -> Int {
  if n == 0 { return acc }
  become genericEven(t, n - 1, acc)
}

// Dispatched through the vtable: 'run' and 'step' may be overridden.
class Base {
  var count = 0
  func run(_ n: Int) -> Int {
    if n == 0 { return count }
    count += 1
    become step(n - 1)
  }
  func step(_ n: Int) -> Int {
    become run(n)
  }
}
final class Sub: Base {
  override func step(_ n: Int) -> Int {
    count += 1
    become run(n)
  }
}

// More arguments than fit in registers.
func manyA(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int, _ f: Int,
           _ g: Int, _ h: Int, _ i: Int, _ j: Int, _ k: Int) -> Int {
  if a == 0 { return k }
  become manyB(a - 1, b, c, d, e, f, g, h, i, j, k &+ j)
}
func manyB(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int, _ f: Int,
           _ g: Int, _ h: Int, _ i: Int, _ j: Int, _ k: Int) -> Int {
  become manyA(a, b, c, d, e, f, g, h, i, j, k)
}

// A struct too large to pass in registers.
struct Large { var a, b, c, d, e, f: Int }
func largeA(_ s: Large, _ n: Int) -> Int {
  if n == 0 { return s.a &+ s.f }
  become largeB(s, n - 1)
}
func largeB(_ s: Large, _ n: Int) -> Int {
  become largeA(s, n)
}

// CHECK: 15000000
print(Walker(stride: 3).even(10_000_000, 0))
// CHECK-NEXT: 10000000
print(Machine().run(10_000_000))
// CHECK-NEXT: 5000000
print(genericEven(One(), 10_000_000, 0))
// CHECK-NEXT: 10000000
print(Base().run(10_000_000))
// CHECK-NEXT: 20000000
print(Sub().run(10_000_000))
// CHECK-NEXT: 10000000
print(manyA(10_000_000, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))
// CHECK-NEXT: 7
print(largeA(Large(a: 3, b: 0, c: 0, d: 0, e: 0, f: 4), 10_000_000))
