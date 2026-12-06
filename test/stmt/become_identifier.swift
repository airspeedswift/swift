// RUN: %target-typecheck-verify-swift
// RUN: %target-typecheck-verify-swift -enable-experimental-feature BecomeStatements

// REQUIRES: swift_feature_BecomeStatements

// 'become' is a contextual keyword: with or without the feature, uses as an
// ordinary identifier keep their meaning.

func become(_ n: Int) -> Int { return n }

func callsFunctionNamedBecome() -> Int {
  return become(1)
}

func callsFunctionNamedBecomeAsStatement() {
  _ = become(1)
}

func localNamedBecome() -> Int {
  var become = 0
  become += 1
  become = 2
  return become
}

struct HasBecome {
  var become: Int
  func read() -> Int { return self.become }
}
