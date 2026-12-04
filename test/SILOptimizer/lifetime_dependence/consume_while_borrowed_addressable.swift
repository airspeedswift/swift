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
// alive until the access ends.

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

struct Holder: ~Copyable {
  var a: A
}

func eat(_ a: consuming A) {}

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
