// RUN: %target-swift-frontend %s -emit-sil -o /dev/null -verify \
// RUN:   -parse-as-library -module-name test \
// RUN:   -enable-experimental-feature Lifetimes \
// RUN:   -enable-experimental-feature Cells

// RUN: %target-swift-frontend %s -emit-sil -o /dev/null -verify -O \
// RUN:   -parse-as-library -module-name test \
// RUN:   -enable-experimental-feature Lifetimes \
// RUN:   -enable-experimental-feature Cells

// REQUIRES: swift_feature_Lifetimes
// REQUIRES: swift_feature_Cells
// REQUIRES: synchronization

// Library types that are addressable for dependencies: a noncopyable `let`
// that contains one must not be consumed while a non-Escapable value that
// borrows it is still in use. See consume_while_borrowed_addressable.swift.

import Synchronization

struct R: ~Escapable {
  @_lifetime(borrow o)
  init<O: ~Copyable>(_ o: borrowing O) {}
  func use() {}
}

struct WithCell: ~Copyable {
  let x = Cell<Int>(1)
  deinit {}
  @_lifetime(borrow self)
  func r() -> R { R(self) }
}

@available(SwiftStdlib 6.0, *)
struct WithAtomic: ~Copyable {
  let x = Atomic<Int>(1)
  deinit {}
  @_lifetime(borrow self)
  func r() -> R { R(self) }
}

@available(SwiftStdlib 6.0, *)
struct WithMutex: ~Copyable {
  let x = Mutex<Int>(1)
  deinit {}
  @_lifetime(borrow self)
  func r() -> R { R(self) }
}

func eat<T: ~Copyable>(_ t: consuming T) {}

func cell() {
  let a = WithCell() // expected-error {{'a' used after consume}}
  let r = a.r()
  eat(a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

func cellOK() {
  let a = WithCell()
  do {
    let r = a.r()
    r.use()
  }
  eat(a)
}

@available(SwiftStdlib 6.0, *)
func atomic() {
  let a = WithAtomic() // expected-error {{'a' used after consume}}
  let r = a.r()
  _ = consume a // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

@available(SwiftStdlib 6.0, *)
func atomicOK() {
  let a = WithAtomic()
  do {
    let r = a.r()
    r.use()
  }
  _ = consume a
}

@available(SwiftStdlib 6.0, *)
func mutex() {
  let a = WithMutex() // expected-error {{'a' used after consume}}
  let r = a.r()
  eat(a) // expected-note {{consumed here}}
  r.use() // expected-note {{used here}}
}

@available(SwiftStdlib 6.0, *)
func mutexOK() {
  let a = WithMutex()
  do {
    let r = a.r()
    r.use()
  }
  eat(a)
}
