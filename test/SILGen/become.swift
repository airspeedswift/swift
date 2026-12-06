// RUN: %target-swift-emit-silgen -enable-experimental-feature BecomeStatements %s | %FileCheck %s

// REQUIRES: swift_feature_BecomeStatements

func pong(_ n: Int) -> Int { return n }

// A 'become' lowers to an 'apply [musttail]' that is immediately followed by
// the return (modulo markers like 'end_formal_scope' that lower to no machine
// code).
// CHECK-LABEL: sil hidden [ossa] @$s6become4pingyS2iF
// CHECK: [[R:%.*]] = apply [musttail] {{.*}} : $@convention(thin) (Int) -> Int
// CHECK-NEXT: end_formal_scope
// CHECK-NEXT: return [[R]]
func ping(_ n: Int) -> Int {
  become pong(n)
}
