// RUN: %target-typecheck-verify-swift -enable-experimental-feature BecomeStatements

// REQUIRES: swift_feature_BecomeStatements

func callee(_ n: Int) -> Int { return n }

// 'become' cannot appear in a 'defer'.
func inDefer(_ n: Int) -> Int {
  defer {
    become callee(n) // expected-error {{'become' cannot transfer control out of a defer statement}}
  }
  return 0
}

// The tail-call expression is type-checked against the function result type.
func mismatch() -> String {
  become callee(0) // expected-error {{cannot convert return expression of type 'Int' to return type 'String'}}
}

// The operand must be the call itself, with nothing applied to its result.
struct Wrapper { var value: Int }
func makeWrapper() -> Wrapper { Wrapper(value: 0) }
func memberOfResult() -> Int {
  become makeWrapper().value // expected-error {{'become' requires a function or method call}}
}

func optionalResult() -> Int? {
  become callee(0) // expected-error {{'become' call returns 'Int', which would have to be converted to 'Int?' after the call}}
}

enum E: Error { case x }
func throwing() throws -> Int { 0 }
func forceTry() -> Int {
  become try! throwing() // expected-error {{'become' requires a function or method call}}
}
func optionalTry() -> Int? {
  become try? throwing() // expected-error {{'become' requires a function or method call}}
}

func asyncCallee() async -> Int { 0 }
func inAsync() async -> Int {
  become await asyncCallee() // expected-error {{'become' is not supported in an 'async' function}}
}

@_transparent
func transparent(_ n: Int) -> Int {
  become callee(n) // expected-error {{'become' is not supported in a '@_transparent' function}}
}

struct HasAccessors {
  var n: Int
  var computed: Int {
    become callee(n) // expected-error {{'become' is not supported in an accessor}}
  }
  subscript(i: Int) -> Int {
    become callee(i) // expected-error {{'become' is not supported in an accessor}}
  }
  init(x: Int) {
    n = x
    become callee(x) // expected-error {{'become' is not supported in an initializer}}
  }
}

final class HasDeinit {
  deinit {
    become voidCallee() // expected-error {{'become' is not supported in a deinitializer}}
  }
}
func voidCallee() {}

func inClosure() -> Int {
  let f: () -> Int = {
    become callee(1)
  }
  return f()
}

func inMultiStmtClosure() -> Int {
  let f: () -> Int = {
    let x = 1
    become callee(x)
  }
  let g = {
    let x = 1
    become callee(x)
  }
  let h: () -> Int = {
    let s = "not an int"
    become callee(s)
    // expected-error@-1 {{cannot convert value of type 'String' to expected argument type 'Int'}}
  }
  return f() + g() + h()
}

func asyncWork() async -> Int { 0 }
func inAsyncClosure() {
  let _: () async -> Int = {
    let x = await asyncWork()
    become callee(x)
    // expected-error@-1 {{'become' is not supported in an 'async' function}}
  }
}

func takesAutoclosure(_ f: @autoclosure () -> Int) -> Int { f() }
func inAutoclosure() -> Int {
  // 'become' is a statement, so it cannot be an @autoclosure expression.
  takesAutoclosure(callee(1))
}

// Calling-convention type mismatches are rejected at compile time.
typealias DefaultThin = @convention(thin) (Int, Int) -> Int
typealias TailThin = @callingConvention(tail) @convention(thin) (Int, Int) -> Int
typealias PreserveNoneThin = @callingConvention(preserveNone) @convention(thin) (Int, Int) -> Int

@callingConvention(preserveNone)
func preserveNoneStep(_ a: Int, _ b: Int) -> Int { a &+ b }

@callingConvention(tail)
func tailStep(_ a: Int, _ b: Int) -> Int { a &+ b }

func defaultStep(_ a: Int, _ b: Int) -> Int { a &+ b }

func testCallingConventionConversions() {
  let okPN: PreserveNoneThin = preserveNoneStep
  let okTail: TailThin = tailStep
  _ = (okPN, okTail)

  let _: DefaultThin = preserveNoneStep
  // expected-error@-1 {{cannot convert value of type '@callingConvention(preserveNone) (Int, Int) -> Int' to specified type 'DefaultThin' (aka '@convention(thin) (Int, Int) -> Int')}}
  let _: PreserveNoneThin = defaultStep
  // expected-error@-1 {{cannot convert value of type '(Int, Int) -> Int' to specified type 'PreserveNoneThin' (aka '@callingConvention(preserveNone) @convention(thin) (Int, Int) -> Int')}}
  let _: DefaultThin = tailStep
  // expected-error@-1 {{cannot convert value of type '@callingConvention(tail) (Int, Int) -> Int' to specified type 'DefaultThin' (aka '@convention(thin) (Int, Int) -> Int')}}
  let _: PreserveNoneThin = tailStep
  // expected-error@-1 {{cannot convert value of type '@callingConvention(tail) (Int, Int) -> Int' to specified type 'PreserveNoneThin' (aka '@callingConvention(preserveNone) @convention(thin) (Int, Int) -> Int')}}

  let _: @callingConvention(preserveNone) @convention(c) (Int) -> Int
  // expected-error@-1 {{'@callingConvention(preserveNone)' cannot be combined with '@convention(c)'}}
  let _: @callingConvention(tail) (Int) async -> Int
  // expected-error@-1 {{'@callingConvention(tail)' cannot be used on an 'async' function}}
}

func inIfSwitchExpr(_ cond: Bool) -> Int {
  let a = if cond {
    become callee(1) // expected-error {{cannot use 'become' to transfer control out of 'if' expression}}
  } else {
    2
  }
  let b = switch cond {
  case true:
    become callee(1) // expected-error {{cannot use 'become' to transfer control out of 'switch' expression}}
  case false:
    2
  }
  return a + b
}

// Nested functions are functions.
func outer(_ n: Int) -> Int {
  func inner(_ m: Int) -> Int {
    become callee(m)
  }
  return inner(n)
}

// The operand is evaluated, including nested calls, before the tail call.
func nestedCall(_ n: Int) -> Int {
  become callee(callee(n))
}

func optionalChain(_ w: Wrapper?) -> Int? {
  become w?.method() // expected-error {{'become' requires a function or method call}}
}
extension Wrapper {
  func method() -> Int { value }
}

func notAFunction(_ n: Int) -> Int {
  become (n) // expected-error {{'become' requires a function or method call}}
}

func voidFunction(_ n: Int) {
  become callee(n) // expected-error {{unexpected non-void return value in void function}}
  // expected-note@-1 {{did you mean to add a return type?}}
}
