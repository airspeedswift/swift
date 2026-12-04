// RUN: %target-swift-frontend %s -emit-sil -o /dev/null -verify \
// RUN:   -parse-as-library -module-name test \
// RUN:   -enable-experimental-feature Lifetimes \
// RUN:   -enable-experimental-feature AddressableTypes

// RUN: %target-swift-frontend %s -emit-sil -o /dev/null -verify -O \
// RUN:   -parse-as-library -module-name test \
// RUN:   -enable-experimental-feature Lifetimes \
// RUN:   -enable-experimental-feature AddressableTypes

// REQUIRES: swift_feature_Lifetimes
// REQUIRES: swift_feature_AddressableTypes

// A noncopyable value must not be consumed while a non-Escapable value that
// borrows it is still in use. When the borrowed type is addressable for
// dependencies, SILGen passes the variable's address to the borrowing call, and
// the read access that the dependent value depends on must keep the variable
// borrowed until the access ends. LifetimeDependenceScopeFixup extends that
// access to the end of the dependent variable's scope, as it does for a
// `consuming` parameter or a `var`.

struct R: ~Escapable {
  @_lifetime(borrow o)
  init<O: ~Copyable>(_ o: borrowing O) {}
  func use() {}
}

@_addressableForDependencies
struct Pinned {
  var v = 0
}

// A noncopyable type that is addressable for dependencies because it contains
// an addressable-for-dependencies member.
struct A: ~Copyable {
  let x = Pinned()
  deinit {}

  @_lifetime(borrow self)
  func r() -> R { R(self) }
}

struct B: ~Copyable {
  var v = 0
  deinit {}
}

struct Holder: ~Copyable {
  var a: A
}

// No deinit, so its fields can be consumed separately.
struct Pair: ~Copyable {
  let a: A
  let b: B
}

func eat(_ a: consuming A) {}
func eatB(_ b: consuming B) {}
func eatPair(_ p: consuming Pair) {}
func takeClosure(_ f: () -> ()) { f() }
func cond() -> Bool { true }

// MARK: - `let` bindings

func letPassToConsuming() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  eat(a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func letConsumeOperator() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  _ = consume a // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func letMoveIntoAggregate() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  let h = Holder(a: a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
  _ = h
}

func letMoveIntoLet() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  let b = a // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
  _ = b
}

func letDependentCopied() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  let r2 = copy r
  eat(a) // expected-note {{consumed here}}
  r2.use() // expected-note {{used here}}
}

func letDependentCaptured() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  eat(a) // expected-note {{consumed here}}
  takeClosure { r.use() } // expected-note {{used here}}
}

// MARK: - Control flow

func consumeOnBothPaths() {
  let a = A() // expected-error 2 {{'a' used after consume}}
  let r = a.r()
  if cond() {
    eat(a) // expected-note {{consumed here}}
  } else {
    _ = consume a // expected-note {{consumed here}}
  }
  r.use() // expected-note 2 {{used here}}
}

func consumeInLoopBody(_ n: Int) {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  for _ in 0..<n {
    r.use()
  }
  eat(a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func borrowOnOnePath() {
  let a = A()
  if cond() {
    let r = a.r()
    r.use()
  }
  eat(a)
}

func borrowInLoop(_ n: Int) {
  let a = A()
  for _ in 0..<n {
    let r = a.r()
    r.use()
  }
  eat(a)
}

// MARK: - Projections

func consumeWholeAggregateWhileFieldBorrowed() {
  let p = Pair(a: A(), b: B()) // expected-error {{'p' used after consume}}
  let r = p.a.r()
  eatPair(p) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func consumeBorrowedField() {
  let p = Pair(a: A(), b: B()) // expected-error {{'p' used after consume}}
  let r = p.a.r()
  eat(p.a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

// Only `p.a` is borrowed.
func consumeOtherField() {
  let p = Pair(a: A(), b: B())
  let r = p.a.r()
  eatB(p.b)
  r.use()
}

// MARK: - `consuming` parameters
//
// The consume of a `consuming` parameter is a [deinit] access, so static
// exclusivity checking also reports the overlap with the read access that the
// dependent value holds.

func paramPassToConsuming(_ a: consuming A) { // expected-error {{'a' used after consume}}
  let r = a.r() // expected-note {{conflicting access is here}}
  eat(a) // expected-error {{overlapping accesses to 'a', but deinitialization requires exclusive access}}
  // expected-note @-1 {{consumed here}}
  r.use() // expected-note {{used here}}
}

func paramConsumeOperator(_ a: consuming A) { // expected-error {{'a' used after consume}}
  let r = a.r() // expected-note {{conflicting access is here}}
  _ = consume a // expected-error {{overlapping accesses to 'a', but modification requires exclusive access}}
  // expected-note @-1 {{consumed here}}
  r.use() // expected-note {{used here}}
}

func paramMoveIntoAggregate(_ a: consuming A) { // expected-error {{'a' used after consume}}
  let r = a.r() // expected-note {{conflicting access is here}}
  let h = Holder(a: a) // expected-error {{overlapping accesses to 'a', but deinitialization requires exclusive access}}
  // expected-note @-1 {{consumed here}}
  r.use() // expected-note {{used here}}
  _ = h
}

// MARK: - The borrow lasts until the dependent variable's scope ends
//
// A `let` and a `consuming` parameter are treated the same way: the borrow
// does not end at the last use of `r`.

func letConsumeAfterLastUseInScope() {
  let a = A() // expected-error {{'a' used after consume}}
  let r = a.r()
  r.use()
  eat(a) // expected-note {{consumed here}}
} // expected-note {{used here}}

func paramConsumeAfterLastUseInScope(_ a: consuming A) { // expected-error {{'a' used after consume}}
  let r = a.r() // expected-note {{conflicting access is here}}
  r.use()
  eat(a) // expected-error {{overlapping accesses to 'a', but deinitialization requires exclusive access}}
  // expected-note @-1 {{consumed here}}
} // expected-note {{used here}}

// MARK: - `var` and `inout`

func varReassignAfterBorrow() {
  var a = A()
  do {
    let r = a.r()
    r.use()
  }
  a = A()
  eat(a)
}

func inoutReassignAfterBorrow(_ a: inout A) {
  do {
    let r = a.r()
    r.use()
  }
  a = A()
}

func inoutReassignWhileBorrowed(_ a: inout A) {
  let r = a.r() // expected-error {{lifetime-dependent variable 'r' escapes its scope}}
  // expected-note @-1 {{it depends on this scoped access to variable 'a'}}
  a = A()
  r.use() // expected-note {{this use of the lifetime-dependent value is out of scope}}
}

// MARK: - Valid: the borrow ends before the consume

func letBorrowThenConsume() {
  let a = A()
  do {
    let r = a.r()
    r.use()
  }
  eat(a)
}

func letBorrowThenConsumeOperator() {
  let a = A()
  do {
    let r = a.r()
    r.use()
  }
  _ = consume a
}

func letBorrowThenMove() {
  let a = A()
  do {
    let r = a.r()
    r.use()
  }
  let h = Holder(a: a)
  _ = h
}

func paramBorrowThenConsume(_ a: consuming A) {
  do {
    let r = a.r()
    r.use()
  }
  eat(a)
}

func letBorrowNoConsume() {
  let a = A()
  let r = a.r()
  r.use()
}

func borrowingParam(_ a: borrowing A) {
  let r = a.r()
  r.use()
}

// MARK: - Other members that make the type addressable for dependencies

@available(SwiftStdlib 6.2, *)
struct WithInlineArray: ~Copyable {
  let x: InlineArray<4, Int> = [1, 2, 3, 4]
  deinit {}

  @_lifetime(borrow self)
  func r() -> R { R(self) }

  var span: Span<Int> {
    @_lifetime(borrow self)
    get { x.span }
  }
}

@available(SwiftStdlib 6.2, *)
func eatInlineArray(_ a: consuming WithInlineArray) {}

@available(SwiftStdlib 6.2, *)
func inlineArrayLet() {
  let a = WithInlineArray() // expected-error {{'a' used after consume}}
  let r = a.r()
  eatInlineArray(a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

@available(SwiftStdlib 6.2, *)
func inlineArraySpan() -> Int {
  let a = WithInlineArray() // expected-error {{'a' used after consume}}
  let s = a.span
  eatInlineArray(a) // expected-note {{consumed here}}
  return s.count // expected-note {{used here}}
}

@available(SwiftStdlib 6.2, *)
func inlineArrayBorrowThenConsume() {
  let a = WithInlineArray()
  do {
    let r = a.r()
    r.use()
  }
  eatInlineArray(a)
}

struct G<T>: ~Copyable {
  let x: T
  deinit {}

  @_lifetime(borrow self)
  func r() -> R { R(self) }
}

func eatG<T>(_ g: consuming G<T>) {}

func genericLet<T>(_ t: T) {
  let g = G(x: t) // expected-error {{'g' used after consume}}
  let r = g.r()
  eatG(g) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func genericConcreteLet(_ t: Int) {
  let g = G(x: t) // expected-error {{'g' used after consume}}
  let r = g.r()
  eatG(g) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func genericBorrowThenConsume<T>(_ t: T) {
  let g = G(x: t)
  do {
    let r = g.r()
    r.use()
  }
  eatG(g)
}
