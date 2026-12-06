// RUN: %target-typecheck-verify-swift -enable-experimental-feature BecomeStatements

// REQUIRES: swift_feature_BecomeStatements

// test/ASTGen/become.swift checks that the new parser builds the same AST.

func callee(_ n: Int) -> Int { n }

// The operand may start on the next line.
func operandOnNextLine(_ n: Int) -> Int {
  become
    callee(n)
}

func operandOnNextLineUnindented(_ n: Int) -> Int {
  become
  callee(n) // expected-warning {{expression following 'become' is treated as an argument of the 'become'}}
  // expected-note@-1 {{indent the expression to silence this warning}}
}

func labeled(_ n: Int) -> Int {
  L: become callee(n) // expected-error {{labels are only valid on loops, if, and switch statements}}
}

func throwingCallee(_ n: Int) throws -> Int { n }

func tryBecome(_ n: Int) -> Int {
  try become callee(n) // expected-error {{'try' must be placed on the tail-called expression}} {{3-7=}} {{14-14=try }}
  // expected-warning@-1 {{no calls to throwing functions occur within 'try' expression}}
}

func tryBecomeThrowing(_ n: Int) throws -> Int {
  try become throwingCallee(n) // expected-error {{'try' must be placed on the tail-called expression}} {{3-7=}} {{14-14=try }}
}

func tryBecomeMissingOperand() -> Int {
  try become // expected-error {{'try' cannot be used with 'become'}}
} // expected-error {{expected expression after 'become'}}

// 'become' followed by an operator, a call with no space, a member access or
// a trailing closure is an expression.
func become(_ n: Int) -> Int { n }
func become(_ f: () -> Int) -> Int { f() }
struct Box { var become: Int }
func callsNamedBecome() -> Int {
  _ = become(1)
  return become { 2 }
}
func variableNamedBecome(_ box: Box) -> Int {
  var become = box.become
  become += 1
  return become
}
