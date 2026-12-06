// RUN: %target-typecheck-verify-swift -verify-ignore-unrelated

// Without the BecomeStatements feature, 'become' is an ordinary identifier.

func callee(_ n: Int) -> Int { n }

func f(_ n: Int) -> Int {
  become callee(n)
  // expected-error@-1 {{cannot find 'become' in scope}}
  // expected-error@-2 {{consecutive statements on a line must be separated by ';'}}
  // expected-warning@-3 {{result of call to 'callee' is unused}}
}
