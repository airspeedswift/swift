// RUN: %target-swift-emit-ir -verify -enable-experimental-feature Embedded -enable-experimental-feature BecomeStatements -parse-as-library -wmo %s -o /dev/null

// REQUIRES: swift_feature_Embedded
// REQUIRES: swift_feature_BecomeStatements

// Embedded Swift specializes every generic function, which would reabstract a
// tail call between generic functions.

func genericLeaf<T>(_ t: T, _ n: Int) -> Int { n }

func genericTail<T>(_ t: T, _ n: Int) -> Int {
  become genericLeaf(t, n) // expected-error {{'become' of a generic function is not supported in Embedded Swift, where every generic function is specialized}}
}

@main
struct Main {
  static func main() {
    _ = genericTail(1, 2)
  }
}
