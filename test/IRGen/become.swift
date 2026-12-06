// RUN: %target-swift-frontend -emit-ir -enable-experimental-feature BecomeStatements %s | %FileCheck %s

// REQUIRES: swift_feature_BecomeStatements

func pong(_ n: Int) -> Int { return n }

// A 'become' is lowered to an LLVM 'musttail' call, which guarantees the tail
// call is turned into a jump (no stack growth).
// CHECK-LABEL: define {{.*}} @"$s6become4pingyS2iF"
// CHECK: musttail call swiftcc {{.*}} @"$s6become4pongyS2iF"
func ping(_ n: Int) -> Int {
  become pong(n)
}

// A method tail calls another method of its type, passing 'self' in the same
// register.
struct Walker {
  var stride: Int
  // CHECK-LABEL: define {{.*}} @"$s6become6WalkerV4walkyS2iF"(
  // CHECK:       musttail call swiftcc i64 @"$s6become6WalkerV4stepyS2iF"(i64 %0, i64 %1)
  func walk(_ n: Int) -> Int { become step(n) }
  func step(_ n: Int) -> Int { n &+ stride }
}

// A generic function tail calls one with the same generic signature, passing
// its type metadata on.
// CHECK-LABEL: define {{.*}} @"$s6become11genericPingySix_SitlF"(
// CHECK:       musttail call swiftcc i64 @"$s6become11genericPongySix_SitlF"(ptr {{.*}}%0, i64 %1, ptr %T)
func genericPing<T>(_ t: T, _ n: Int) -> Int { become genericPong(t, n) }
func genericPong<T>(_ t: T, _ n: Int) -> Int { n }

// A call through a table of thin function values.
typealias Handler = @convention(thin) (Int) -> Int
let handlers: [Handler] = [pong]
// CHECK-LABEL: define {{.*}} @"$s6become8dispatchyS2iF"(
// CHECK:       musttail call swiftcc i64 %{{.*}}(i64 %0)
func dispatch(_ n: Int) -> Int { become handlers[n & 0](n) }
