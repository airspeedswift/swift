// RUN: %target-swift-emit-silgen -verify -enable-experimental-feature BecomeStatements %s -o /dev/null

// REQUIRES: swift_feature_BecomeStatements

// Until the code generator can tail-call a function that propagates an error,
// a throwing 'become' is diagnosed.
enum E: Error { case x }
func throwingLeaf(_ n: Int) throws(E) -> Int { throw .x }
func throwingTail(_ n: Int) throws(E) -> Int {
  become try throwingLeaf(n)
  // expected-error@-1 {{'become' of a throwing function is not supported yet}}
}
