# Guaranteed tail calls (GuaranteedTailCall)

## Overview

A `become` statement ends the current function by calling another function and returning its result, and guarantees that the call reuses the caller's stack frame. A chain of `become` calls therefore runs in constant stack space at every optimization level. When the compiler cannot make that guarantee for a particular `become`, it reports an error rather than emitting an ordinary call.

`become` is an experimental feature, enabled with `-enable-experimental-feature BecomeStatements`.

```swift
typealias Handler = @convention(thin) (inout Interpreter, Int) -> Int

func opAdd(_ vm: inout Interpreter, _ pc: Int) -> Int {
  vm.push(vm.pop() &+ vm.pop())
  become handlers[vm.opcode(at: pc + 1)](&vm, pc + 1)
}
```

## The caller's values end before the call

Because the caller's frame is gone once the callee runs, the caller's local values reach the end of their lifetimes before the call, as they would before a `return`. A value the callee needs must be handed to it: pass an owned value to a `consuming` parameter, pass a value of a trivial type, or forward one of the caller's own parameters.

A call that borrows a value the caller owns cannot be a tail call:

```swift
func sum(_ total: inout Int, _ n: Int) -> Int {
  var running = total
  become accumulate(&running, n) // error: 'become' cannot guarantee a tail call because the call borrows a value that the caller owns
}
```

Neither can a call after which code must still run, such as a `defer` block, or the end of an access that is checked dynamically for exclusivity, as for a global variable or class property passed `inout`:

```swift
func process(_ input: Input) -> Int {
  defer { log("done") }
  become step(input) // error: 'become' cannot guarantee a tail call because code must run after the call returns
}
```

## The callee must have the caller's signature

A tail call reuses the caller's frame, so the callee must receive its arguments and return its result the same way as the caller. The callee must have the same parameter types, result type, thrown error type and generic signature as the calling function, and be the same kind of function: a free function or a `@convention(thin)` function value, a method of the same type, or a generic function with the same generic signature. Parameter labels and ownership modifiers do not need to match.

```swift
func two(_ a: Int, _ b: Int) -> Int { a &+ b }

func one(_ a: Int) -> Int {
  become two(a, a) // error: 'become' cannot guarantee a tail call because the callee takes different parameters from the caller
}
```

Calling a closure value from a function that is not a closure, or a generic function from a non-generic one, does not meet this rule, because the callee takes a context or generic metadata that the caller does not. A class reference is passed the same way whatever its class, so an override can tail call a method of its base class.

A struct too large to pass in registers is passed through memory. A tail call can forward one of the caller's own parameters of such a type, but not a value the caller builds, which would live in the frame the tail call reuses.

In Embedded Swift, where every generic function is specialized, `become` cannot call a generic function.

## Where `become` may appear

`become` may appear in the body of a function or method. It is not supported in an `async` function, an initializer, a deinitializer, an accessor, a closure, or a `@_transparent` function, and not in a `defer` block. Its operand must be a call whose result is the function's result as is: a member of the result, a conversion of it, `try!` and `try?` are not allowed.
