// RUN: %target-run-simple-swift(-enable-experimental-feature Embedded -enable-experimental-feature BecomeStatements -parse-as-library -wmo %target-embedded-posix-shim) | %FileCheck %s
// RUN: %target-run-simple-swift(-enable-experimental-feature Embedded -enable-experimental-feature BecomeStatements -parse-as-library -wmo -O %target-embedded-posix-shim) | %FileCheck %s
// RUN: %target-run-simple-swift(-enable-experimental-feature Embedded -enable-experimental-feature BecomeStatements -parse-as-library -wmo -Osize %target-embedded-posix-shim) | %FileCheck %s

// REQUIRES: executable_test
// REQUIRES: swift_feature_Embedded
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64

// A threaded interpreter in Embedded Swift: handlers dispatch to one another
// through a table of thin function values with guaranteed tail calls, ten
// million deep, in constant stack.

final class Machine {
  var pc = 0
  var acc = 0
  let code: [UInt8]
  init(_ code: [UInt8]) { self.code = code }
}

typealias Handler = @convention(thin) (Machine, Int) -> Int

func opAdd(_ m: Machine, _ fuel: Int) -> Int {
  m.acc &+= 1
  m.pc = (m.pc + 1) % m.code.count
  become next(m, fuel)
}

func opDouble(_ m: Machine, _ fuel: Int) -> Int {
  m.acc &+= m.acc
  m.pc = (m.pc + 1) % m.code.count
  become next(m, fuel)
}

func next(_ m: Machine, _ fuel: Int) -> Int {
  if fuel == 0 { return m.acc }
  become handlers[Int(m.code[m.pc])](m, fuel - 1)
}

let handlers: [Handler] = [opAdd, opDouble]

@main
struct Main {
  static func main() {
    // CHECK: 10000000
    print(next(Machine([0]), 10_000_000))
    // CHECK-NEXT: done
    print("done")
  }
}
