// RUN: %empty-directory(%t)
// RUN: split-file %s %t
// RUN: %target-build-swift-dylib(%t/%target-library-name(Lib)) %t/Lib.swift -module-name Lib -emit-module -emit-module-path %t/Lib.swiftmodule -O -enable-experimental-feature BecomeStatements
// RUN: %target-build-swift %t/main.swift -I %t -L %t -lLib -o %t/main %target-rpath(%t) -O
// RUN: %target-codesign %t/main %t/%target-library-name(Lib)
// RUN: %target-run %t/main %t/%target-library-name(Lib) | %FileCheck %s
// RUN: %target-build-swift %t/main.swift -I %t -L %t -lLib -o %t/main.onone %target-rpath(%t) -Onone
// RUN: %target-codesign %t/main.onone
// RUN: %target-run %t/main.onone %t/%target-library-name(Lib) | %FileCheck %s
// RUN: %target-swift-frontend -emit-sil -O -I %t %t/main.swift -module-name main | %FileCheck --check-prefix=SIL %s

// REQUIRES: executable_test
// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64
// UNSUPPORTED: OS=windows-msvc

// '@inlinable' functions that use 'become' keep their guaranteed tail calls
// when a client deserializes their bodies; the client neither inlines nor
// specializes them, and does not need the feature itself.

//--- Lib.swift
@inlinable
public func ping(_ n: Int) -> Int {
  if n == 0 { return 0 }
  become pong(n - 1)
}

@inlinable
public func pong(_ n: Int) -> Int {
  if n == 0 { return 1 }
  become ping(n - 1)
}

@inlinable
public func genericPing<T>(_ t: T, _ n: Int) -> Int {
  if n == 0 { return 2 }
  become genericPong(t, n - 1)
}

@inlinable
public func genericPong<T>(_ t: T, _ n: Int) -> Int {
  if n == 0 { return 3 }
  become genericPing(t, n - 1)
}

//--- main.swift
import Lib

// SIL-LABEL: sil @main :
// SIL:         function_ref @$s3Lib4pingyS2iF
// SIL:         function_ref @$s3Lib11genericPingySix_SitlF
// SIL-LABEL: } // end sil function 'main'
// SIL-NOT:   sil shared {{.*}}@$s3Lib11genericPingySix_SitlFSi_Tg5

// CHECK: 0
print(ping(10_000_000))
// CHECK-NEXT: 2
print(genericPing("x", 10_000_000))
