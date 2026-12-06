//===--- BecomeTailCallChecker.swift --------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

import AST
import SIL
import SILBridging

/// Prepares and checks the guaranteed tail calls written with `become`.
///
/// SILGen emits `become f(args)` as an `apply [musttail]` (or `try_apply
/// [musttail]`) followed by the function's ordinary return-path cleanups and a
/// return. LLVM can only honour `musttail` if the callee has the caller's
/// signature and nothing that emits code runs between the call and the
/// return, so this pass:
///
/// 1. Checks the callee's signature. The callee must be the same kind of
///    function as the caller (a thin function, a method, a witness method, a
///    closure...), with the same generic signature and the same parameter
///    types, so that it receives its arguments where the caller received its
///    own. This is checked here rather than in IRGen so that the answer does
///    not depend on what the optimizer did to the call.
///
/// 2. Ends the caller's lifetimes *before* the call. A `become` transfers
///    control: the caller's frame is gone once the callee runs, so the locals
///    that the call does not use are destroyed and their storage deallocated
///    before the call, exactly as their scopes would end on a `return`. Their
///    `destroy_value`, `destroy_addr`, `dealloc_stack`, `dealloc_box`,
///    `end_borrow`, `end_access` and `end_lifetime` instructions move to just
///    before the call.
///
/// 3. Diagnoses what remains. A call that borrows a value the caller owns, or
///    points into the caller's storage, needs that value or storage to outlive
///    the call, which a tail call cannot provide. Any other code after the
///    call (a `defer` body, a dynamic exclusivity check) cannot run either.
///
/// It runs late in the mandatory pipeline, after the move-only and consume
/// checkers have turned the copies and destroys of a forwarded owned value
/// into a move, so `become f(consume x)` and `become f(x)` with a `consuming`
/// parameter leave nothing behind to diagnose, and before any optimization,
/// so it sees the same SIL at every optimization level.
let becomeTailCallChecker = FunctionPass(name: "become-tail-call-checker") {
  (function: Function, context: FunctionPassContext) in

  if function.wasDeserializedCanonical || !function.hasMustTailCall {
    return
  }
  let tailCalls = function.instructions.compactMap { inst -> FullApplySite? in
    guard let apply = inst as? FullApplySite, apply.isMustTailCall else {
      return nil
    }
    return apply
  }
  for apply in tailCalls {
    let isTailCall: Bool
    if context.options.enableEmbeddedSwift && !apply.substitutionMap.isEmpty {
      // Specializing the caller and the callee would reabstract the call.
      context.diagnosticEngine.diagnose(.become_generic_in_embedded, at: apply.location)
      isTailCall = false
    } else if let mismatch = SignatureMismatch(of: apply, in: function) {
      context.diagnosticEngine.diagnose(.become_signature_mismatch, mismatch.rawValue,
                                        at: apply.location)
      context.diagnosticEngine.diagnose(.become_signature_mismatch_hint, at: apply.location)
      if mismatch == .kindOfFunction &&
         apply.callee.type.functionTypeRepresentation == .thick &&
         apply.callee.type.functionCallingConvention == .default {
        context.diagnosticEngine.diagnose(.become_closure_convention_hint, at: apply.location)
      }
      isTailCall = false
    } else {
      isTailCall = checkAndPrepare(tailCall: apply, context)
    }
    if !isTailCall {
      // The error fails the compilation. Make the call an ordinary one, so
      // that the SIL stays valid, and drop its musttail_invariant marker.
      apply.set(isMustTailCall: false, context)
      eraseInvariantMarkers(in: apply.parentBlock, context)
    }
  }

  // Any remaining musttail_invariant in a block with no [musttail] apply means
  // an earlier pass dropped the tail call; fail compilation naming the become.
  var orphanedMarkers: [Instruction] = []
  for inst in function.instructions where inst.isMustTailInvariantBuiltin {
    let hasMustTail = inst.parentBlock.instructions.contains {
      ($0 as? FullApplySite)?.isMustTailCall == true
    }
    if !hasMustTail {
      orphanedMarkers.append(inst)
    }
  }
  for marker in orphanedMarkers {
    context.diagnosticEngine.diagnose(.become_lost_tail_call, at: marker.location)
    context.erase(instruction: marker)
  }
}

private func eraseInvariantMarkers(in block: BasicBlock, _ context: FunctionPassContext) {
  let markers = block.instructions.filter { $0.isMustTailInvariantBuiltin }
  for marker in markers {
    context.erase(instruction: marker)
  }
}

/// How a tail call's callee differs from its caller, in the order of the
/// `become_signature_mismatch` diagnostic.
private enum SignatureMismatch: Int {
  case kindOfFunction = 0
  case genericSignature
  case parameters
  case resultType
  case thrownError
  case differentSelf
  case callingConvention

  private static func isNativeSwiftRepresentation(_ rep: FunctionTypeRepresentation) -> Bool {
    switch rep {
    case .thin, .thick, .method, .witnessMethod, .closure:
      return true
    default:
      return false
    }
  }

  init?(of apply: FullApplySite, in caller: Function) {
    let calleeType = apply.callee.type
    let callerType = BridgedType.createSILType(caller.loweredFunctionType.bridged).type
    let calleeCC = calleeType.functionCallingConvention
    let callerCC = callerType.functionCallingConvention
    if calleeCC != callerCC {
      self = .callingConvention
      return
    }
    if calleeType.hasAutoreleasedResult != callerType.hasAutoreleasedResult {
      self = .resultType
      return
    }
    // '@callingConvention(tail)' (swifttailcc) and '@callingConvention(preserveNone)'
    // pass the closure context in a caller-saved register, and swifttailcc pops
    // stack arguments in the callee, so thin functions and closures with
    // different capture signatures can tail-call each other directly.
    if callerCC != .default {
      if !Self.isNativeSwiftRepresentation(calleeType.functionTypeRepresentation) ||
         !Self.isNativeSwiftRepresentation(callerType.functionTypeRepresentation) {
        self = .kindOfFunction
        return
      }
      return nil
    }
    if calleeType.functionTypeRepresentation != callerType.functionTypeRepresentation {
      self = .kindOfFunction
      return
    }
    // The generic signature determines the metadata and witness table
    // parameters that are passed after the formal parameters.
    if calleeType.invocationGenericSignatureOfFunction != callerType.invocationGenericSignatureOfFunction {
      self = .genericSignature
      return
    }
    // The call's arguments, including indirect results and `self`, take the
    // places of the caller's own arguments. Ownership conventions do not
    // matter: an owned and a guaranteed value are passed the same way.
    let arguments = Array(apply.arguments)
    let callerArguments = Array(caller.arguments)
    if arguments.count != callerArguments.count ||
       zip(arguments, callerArguments).contains(where: { !isPassedTheSameWay($0.type, $1.type) }) {
      self = .parameters
      return
    }
    // Under Swift's default calling convention, 'swiftself' is passed in a
    // callee-saved register (x20 on arm64, r13 on x86-64), so a method cannot
    // tail-call a method on a different instance without clobbering the
    // caller's saved register.
    if calleeType.hasSwiftSelfParameter && callerType.hasSwiftSelfParameter,
       let argSelf = arguments.last, let callerSelf = callerArguments.last,
       !isSameSelfValue(argSelf, as: callerSelf) {
      self = .differentSelf
      return
    }
    return nil
  }
}

private func unwrapIdentity(_ value: Value) -> Value {
  var v = value
  while true {
    switch v {
    case let bbi as BeginBorrowInst:
      v = bbi.borrowedValue
    case let cvi as CopyValueInst:
      v = cvi.fromValue
    case let mvi as MoveValueInst:
      v = mvi.fromValue
    case let ui as UpcastInst:
      v = ui.fromInstance
    case let urci as UncheckedRefCastInst:
      v = urci.fromInstance
    case let oeri as OpenExistentialRefInst:
      v = oeri.existential
    case let ieri as InitExistentialRefInst:
      v = ieri.instance
    case let mdi as MarkDependenceInst:
      v = mdi.value
    case let eilri as EndInitLetRefInst:
      v = eilri.operand.value
    case let uoi as UncheckedOwnershipInst:
      v = uoi.operand.value
    case let uoci as UncheckedOwnershipConversionInst:
      v = uoci.operand.value
    default:
      return v
    }
  }
}

private func isSameSelfValue(_ a: Value, as b: Value) -> Bool {
  unwrapIdentity(a) === unwrapIdentity(b)
}

/// Whether a value of type `a` is passed as one of type `b` is: they are the
/// same type, or both are class references, which are passed as pointers
/// whatever their class (an override's `self` and the overridden method's).
private func isPassedTheSameWay(_ a: Type, _ b: Type) -> Bool {
  if a == b {
    return true
  }
  return a.isObject && b.isObject && a.isClass && b.isClass
}

/// Returns false if the call cannot be a tail call, after diagnosing why.
private func checkAndPrepare(tailCall apply: FullApplySite, _ context: FunctionPassContext) -> Bool {
  // SILGen shares one epilog between all returns, and one between all throws.
  // Cleanups in a shared epilog belong to every path that reaches it, so they
  // cannot move before this call alone; copy them into the epilog's
  // predecessors first.
  switch apply {
  case let a as ApplyInst:
    unshareEpilogs(reachedFrom: a.parentBlock.terminator, context)
  case let ta as TryApplyInst:
    unshareEpilogs(reachedFrom: ta.normalBlock.terminator, context)
    unshareEpilogs(reachedFrom: ta.errorBlock.terminator, context)
  default:
    break
  }

  // Each path out of the call: the code between the call and a 'return' or
  // 'throw'. A plain apply has one; a try_apply has its normal and error edges.
  var paths: [[Instruction]] = []
  switch apply {
  case let a as ApplyInst:
    guard let path = tailPath(from: a.next!, context) else {
      diagnoseCodeAfterCall(apply, context)
      return false
    }
    paths.append(path)
  case let ta as TryApplyInst:
    guard let normal = tailPath(from: ta.normalBlock.instructions.first!, context),
          let error = tailPath(from: ta.errorBlock.instructions.first!, context) else {
      diagnoseCodeAfterCall(apply, context)
      return false
    }
    paths.append(normal)
    paths.append(error)
  default:
    return false
  }

  let plusZeroBorrows = findPlusZeroBorrows(for: apply, in: apply.parentFunction)

  var callRoots = Roots(context)
  defer { callRoots.deinitialize() }
  let callRootsAreKnown = apply.operands.allSatisfy { op in
    if plusZeroBorrows.contains(where: { $0.operand == op }) {
      return true
    }
    return callRoots.collect(from: op.value, context)
  }

  // Plan the moves before changing anything, so a diagnosed function is left
  // as the earlier passes produced it.
  var toMove: [Instruction] = []
  var toEraseAfterCall: [Instruction] = []
  let canEraseDestroyOfOwned = { (inst: Instruction) -> Bool in
    guard let dv = inst as? DestroyValueInst else { return false }
    return plusZeroBorrows.contains { $0.loadToReplace != nil && $0.owned === dv.destroyedValue }
  }
  for inst in paths[0] {
    if let endBorrow = inst as? EndBorrowInst,
       plusZeroBorrows.contains(where: { $0.beginBorrow != nil && $0.beginBorrow! === endBorrow.operand.value }) {
      toEraseAfterCall.append(endBorrow)
    } else if canEraseDestroyOfOwned(inst) {
      toEraseAfterCall.append(inst)
    } else if callRootsAreKnown && isMovableLifetimeEnd(inst, disjointFrom: callRoots, context) {
      toMove.append(inst)
    } else if !inst.emitsNoMachineCode {
      diagnose(blockingInstruction: inst, apply, context)
      return false
    }
  }
  // A try_apply's error edge repeats the normal edge's cleanups. Each one that
  // moves before the call has its twin on the error edge deleted; the error
  // edge may hold nothing else that emits code.
  var duplicates: [Instruction] = []
  if paths.count > 1 {
    for inst in paths[1] {
      if let endBorrow = inst as? EndBorrowInst,
         plusZeroBorrows.contains(where: { $0.beginBorrow != nil && $0.beginBorrow! === endBorrow.operand.value }) {
        toEraseAfterCall.append(endBorrow)
      } else if canEraseDestroyOfOwned(inst) {
        toEraseAfterCall.append(inst)
      } else if endsLifetime(inst),
                toMove.contains(where: { isSameLifetimeEnd($0, inst) }),
                !duplicates.contains(where: { isSameLifetimeEnd($0, inst) }) {
        duplicates.append(inst)
      } else if !inst.emitsNoMachineCode {
        diagnose(blockingInstruction: inst, apply, context)
        return false
      }
    }
    let needsTwin = toMove.filter { !$0.emitsNoMachineCode }
    if needsTwin.contains(where: { inst in !duplicates.contains(where: { isSameLifetimeEnd($0, inst) }) }) {
      diagnoseCodeAfterCall(apply, context)
      return false
    }
  }

  var unownedForApply: [(Operand, Value)] = []
  for borrow in plusZeroBorrows {
    if let load = borrow.loadToReplace {
      let loadBuilder = Builder(before: load, context)
      let lb = loadBuilder.createLoadBorrow(fromAddress: load.address)
      let unowned = loadBuilder.createUncheckedOwnershipConversion(
        operand: lb, resultOwnership: .unowned)
      loadBuilder.createEndBorrow(of: lb)
      var replacement: Value = loadBuilder.createUncheckedOwnershipConversion(
        operand: unowned, resultOwnership: .guaranteed)
      if let cf = borrow.owned as? ConvertFunctionInst {
        let cfBuilder = Builder(before: cf, context)
        replacement = cfBuilder.createConvertFunction(
          originalFunction: replacement, resultType: cf.type,
          kind: cf.conversionKind)
      }
      borrow.operand.set(to: replacement, context)
    } else {
      let defBuilder = Builder(afterDefinitionOf: borrow.owned, context)
      let unowned = defBuilder.createUncheckedOwnershipConversion(
        operand: borrow.owned, resultOwnership: .unowned)
      unownedForApply.append((borrow.operand, unowned))
    }
  }
  for inst in toEraseAfterCall {
    context.erase(instruction: inst)
  }
  for inst in toMove {
    inst.move(before: apply, context)
  }
  let applyBuilder = Builder(before: apply, context)
  for (op, unowned) in unownedForApply {
    let guaranteed = applyBuilder.createUncheckedOwnershipConversion(
      operand: unowned, resultOwnership: .guaranteed)
    op.set(to: guaranteed, context)
  }
  for borrow in plusZeroBorrows {
    if let bbi = borrow.beginBorrow, bbi.uses.isEmpty {
      context.erase(instruction: bbi)
    }
    if let load = borrow.loadToReplace {
      // Erase any remaining destroys/debug_values before erasing the dead +1 load.
      for use in Array(borrow.owned.uses) {
        if use.instruction is DestroyValueInst || use.instruction is DebugValueInst {
          context.erase(instruction: use.instruction)
        }
      }
      if let cf = borrow.owned as? ConvertFunctionInst, cf.uses.isEmpty {
        context.erase(instruction: cf)
      }
      for use in Array(load.uses) where use.instruction is DebugValueInst {
        context.erase(instruction: use.instruction)
      }
      if load.uses.isEmpty {
        context.erase(instruction: load)
      }
    }
  }
  for inst in duplicates {
    context.erase(instruction: inst)
  }
  return true
}

/// A +1 copy loaded from storage that outlives the tail call (a 'let' global or
/// an immutable property of a borrowed/forwarded parameter), borrowed only by
/// `apply`. Replacing `load [copy]` with a +0 borrow (or releasing the +1 copy
/// before `apply`) leaves the underlying value alive at +0 for the whole call
/// with zero retain/release traffic even at `-Onone`.
private struct PlusZeroBorrow {
  let operand: Operand
  let beginBorrow: BeginBorrowInst?
  let owned: Value
  let loadToReplace: LoadInst?
}

private func findPlusZeroBorrows(for apply: FullApplySite, in function: Function) -> [PlusZeroBorrow] {
  var result: [PlusZeroBorrow] = []
  var claimedOwned: [Value] = []
  for op in apply.operands where !op.endsLifetime && !op.isTypeDependent {
    let beginBorrow = op.value as? BeginBorrowInst
    let owned = beginBorrow?.borrowedValue ?? op.value
    guard owned.ownership == .owned,
          !claimedOwned.contains(where: { $0 === owned }) else {
      continue
    }
    // Only rewrite when this operand (or its begin_borrow) and its lifetime
    // ends are the only uses of `owned`.
    let borrowUsesOk = beginBorrow?.uses.allSatisfy { $0 == op || $0.instruction is EndBorrowInst } ?? true
    let ownedUsesOk = owned.uses.allSatisfy { use in
      if let bbi = beginBorrow {
        return use.instruction === bbi || use.instruction is DestroyValueInst || use.instruction is DebugValueInst
      }
      return use == op || use.instruction is DestroyValueInst || use.instruction is DebugValueInst
    }
    guard borrowUsesOk && ownedUsesOk,
          isLoadedFromImmutableStorageOutlivingCall(owned, in: function, apply: apply) else {
      continue
    }
    var loadToReplace: LoadInst? = nil
    if let load = owned as? LoadInst, load.loadOwnership == .copy {
      loadToReplace = load
    } else if let cf = owned as? ConvertFunctionInst,
              let load = cf.fromFunction as? LoadInst,
              load.loadOwnership == .copy,
              load.uses.allSatisfy({ $0.instruction === cf || $0.instruction is DebugValueInst }) {
      loadToReplace = load
    }
    claimedOwned.append(owned)
    result.append(PlusZeroBorrow(operand: op, beginBorrow: beginBorrow, owned: owned, loadToReplace: loadToReplace))
  }
  return result
}

private func isLoadedFromImmutableStorageOutlivingCall(_ value: Value, in function: Function,
                                                       apply: FullApplySite) -> Bool {
  var v = value
  while true {
    switch v {
    case let cfi as ConvertFunctionInst:
      v = cfi.fromFunction
    case let ui as UpcastInst:
      v = ui.fromInstance
    case let urci as UncheckedRefCastInst:
      v = urci.fromInstance
    case let mvi as MoveValueInst:
      v = mvi.fromValue
    default:
      guard let load = v as? LoadInst else {
        return false
      }
      if load.loadOwnership == .copy {
        return addressOutlivesCallImmutably(load.address, loadedBy: load, in: function, apply: apply)
      }
      if load.loadOwnership == .take, let allocStack = load.address as? AllocStackInst {
        return isArrayElementBorrowOutlivingCall(from: allocStack, loadedBy: load,
                                                 in: function, apply: apply)
      }
      return false
    }
  }
}

private func isArraySubscriptGetter(_ fn: Function) -> Bool {
  fn.name == "$sSayxSicig" || fn.name == "$ss15ContiguousArrayVyxSicig" ||
    fn.hasSemanticsAttribute("array.get_element")
}

private func isSafeReadOnlyHelper(_ fn: Function) -> Bool {
  isArraySubscriptGetter(fn) ||
    fn.name == "$ss4SpanVsRi_zrlE11_checkIndexyySiF" ||
    fn.name == "$ss17_assertionFailure__4file4line5flagss5NeverOs12StaticStringV_A2HSus6UInt32VtF"
}

private func isArrayElementBorrowOutlivingCall(from allocStack: AllocStackInst,
                                               loadedBy load: LoadInst,
                                               in function: Function,
                                               apply: FullApplySite) -> Bool {
  var getterApply: ApplyInst? = nil
  var copyFromAddr: CopyAddrInst? = nil
  for use in allocStack.uses {
    let inst = use.instruction
    if inst === load || inst is DeallocStackInst || inst is DebugValueInst {
      continue
    }
    if let ai = inst as? ApplyInst,
       getterApply == nil, copyFromAddr == nil,
       use.index == ApplyOperandConventions.firstArgumentIndex,
       let callee = ai.referencedFunction,
       isArraySubscriptGetter(callee) {
      getterApply = ai
      continue
    }
    if let cai = inst as? CopyAddrInst,
       getterApply == nil, copyFromAddr == nil,
       cai.destination === allocStack, !cai.isTakeOfSource, cai.isInitializationOfDestination {
      copyFromAddr = cai
      continue
    }
    return false
  }
  if let cai = copyFromAddr {
    return addressOutlivesCallImmutably(cai.source, loadedBy: cai, in: function, apply: apply)
  }
  guard let getter = getterApply, let arrayArg = getter.arguments.last else {
    return false
  }
  return valueOutlivesCall(arrayArg, in: function, apply: apply,
                           allowingUnmutatedClassPropertyUpTo: getter)
}

private func noClassPropertyMutationInFunction(_ function: Function,
                                               fieldIndex: Int,
                                               exceptAllowedApply allowedApply: FullApplySite?,
                                               tailCall: FullApplySite) -> Bool {
  for inst in function.instructions {
    if inst === tailCall || inst === allowedApply {
      continue
    }
    if let bai = inst as? BeginAccessInst,
       bai.accessKind != .read {
      if case .class(let re) = bai.address.accessBase, re.fieldIndex == fieldIndex {
        return false
      }
    }
    if let store = inst as? StoreInst {
      if case .class(let re) = store.destination.accessBase, re.fieldIndex == fieldIndex {
        return false
      }
    }
    if let assign = inst as? AssignInst {
      if case .class(let re) = assign.destination.accessBase, re.fieldIndex == fieldIndex {
        return false
      }
    }
    if let call = inst as? FullApplySite {
      if let callee = call.referencedFunction, isSafeReadOnlyHelper(callee) {
        continue
      }
      let allArgsTrivial = call.arguments.allSatisfy { $0.type.objectType.isTrivial(in: function) }
      if !allArgsTrivial {
        return false
      }
    }
  }
  return true
}

private func noPointerMutationInFunction(_ function: Function,
                                         exceptAllowedInst allowedInst: Instruction?,
                                         tailCall: FullApplySite) -> Bool {
  for inst in function.instructions {
    if inst === tailCall || inst === allowedInst {
      continue
    }
    switch inst {
    case let bai as BeginAccessInst where bai.accessKind != .read:
      if case .pointer = bai.address.accessBase { return false }
    case let store as StoreInst:
      if case .pointer = store.destination.accessBase { return false }
    case let assign as AssignInst:
      if case .pointer = assign.destination.accessBase { return false }
    case let cai as CopyAddrInst:
      if cai.isTakeOfSource {
        if case .pointer = cai.source.accessBase { return false }
      }
      if case .pointer = cai.destination.accessBase { return false }
    case let dai as DestroyAddrInst:
      if case .pointer = dai.destroyedAddress.accessBase { return false }
    case let call as FullApplySite:
      if let callee = call.referencedFunction, isSafeReadOnlyHelper(callee) {
        continue
      }
      return false
    default:
      break
    }
  }
  return true
}

private func addressChainDependenciesOutliveCall(_ address: Value, in function: Function,
                                                 apply: FullApplySite) -> Bool {
  var cur = address
  while true {
    switch cur {
    case let bai as BeginAccessInst:
      cur = bai.address
    case let iai as IndexAddrInst:
      cur = iai.base
    case let seai as StructElementAddrInst:
      cur = seai.struct
    case let teai as TupleElementAddrInst:
      cur = teai.tuple
    case let mdi as MarkDependenceInst:
      let baseOk = mdi.base.type.isAddress
        ? addressOutlivesCallImmutably(mdi.base, loadedBy: nil, in: function, apply: apply)
        : valueOutlivesCall(mdi.base, in: function, apply: apply)
      guard baseOk else { return false }
      cur = mdi.value
    default:
      return true
    }
  }
}

private func pointerValueOutlivesCall(_ value: Value, in function: Function,
                                      apply: FullApplySite) -> Bool {
  var cur = value
  while true {
    switch cur {
    case let sei as StructExtractInst:
      cur = sei.struct
    case let tei as TupleExtractInst:
      cur = tei.tuple
    case let uedi as UncheckedEnumDataInst:
      cur = uedi.enum
    case let mdi as MarkDependenceInst:
      let baseOk = mdi.base.type.isAddress
        ? addressOutlivesCallImmutably(mdi.base, loadedBy: nil, in: function, apply: apply)
        : valueOutlivesCall(mdi.base, in: function, apply: apply)
      guard baseOk else { return false }
      cur = mdi.value
    case let atp as AddressToPointerInst:
      return addressOutlivesCallImmutably(atp.address, loadedBy: nil, in: function, apply: apply)
    case let bbi as BeginBorrowInst:
      cur = bbi.borrowedValue
    case let arg as FunctionArgument:
      switch arg.ownership {
      case .guaranteed, .none:
        return true
      case .owned:
        return apply.operands.contains { $0.endsLifetime && unwrapIdentity($0.value) === arg }
      case .unowned:
        return false
      }
    case let arg as Argument:
      guard let pred = arg.parentBlock.singlePredecessor,
            let sw = pred.terminator as? SwitchEnumInst else {
        return false
      }
      cur = sw.enumOp
    default:
      return valueOutlivesCall(cur, in: function, apply: apply)
    }
  }
}

private func addressOutlivesCallImmutably(_ address: Value, loadedBy load: Instruction?,
                                          in function: Function,
                                          apply: FullApplySite,
                                          allowingUnmutatedClassPropertyUpTo allowedApply: FullApplySite? = nil) -> Bool {
  guard addressChainDependenciesOutliveCall(address, in: function, apply: apply) else {
    return false
  }
  switch address.accessBase {
  case .global(let g):
    return g.isLet
  case .argument(let arg):
    return arg.convention == .indirectInGuaranteed
  case .class(let refElem):
    guard valueOutlivesCall(refElem.instance, in: function, apply: apply,
                            allowingUnmutatedClassPropertyUpTo: allowedApply) else {
      return false
    }
    if refElem.fieldIsLet {
      return true
    }
    // Allow reading a stored property (such as 'prog.code') of an outliving
    // object that is also forwarded to the tail call when the caller performs
    // no mutations or reference-taking calls before the tail call.
    let instanceRoot = unwrapIdentity(refElem.instance)
    let forwardedToCall = apply.arguments.contains { unwrapIdentity($0) === instanceRoot }
    return forwardedToCall &&
           noClassPropertyMutationInFunction(function, fieldIndex: refElem.fieldIndex,
                                             exceptAllowedApply: allowedApply,
                                             tailCall: apply)
  case .tail(let refTail):
    return refTail.isImmutable && valueOutlivesCall(refTail.instance, in: function, apply: apply)
  case .pointer(let pta):
    return pointerValueOutlivesCall(pta.pointer, in: function, apply: apply) &&
           noPointerMutationInFunction(function, exceptAllowedInst: load, tailCall: apply)
  default:
    return false
  }
}

private func valueOutlivesCall(_ value: Value, in function: Function, apply: FullApplySite,
                               allowingUnmutatedClassPropertyUpTo allowedApply: FullApplySite? = nil) -> Bool {
  var cur = value
  while true {
    switch cur {
    case let sei as StructExtractInst:
      cur = sei.struct
      continue
    case let tei as TupleExtractInst:
      cur = tei.tuple
      continue
    case let mdi as MarkDependenceInst:
      let baseOk = mdi.base.type.isAddress
        ? addressOutlivesCallImmutably(mdi.base, loadedBy: nil, in: function, apply: apply,
                                       allowingUnmutatedClassPropertyUpTo: allowedApply)
        : valueOutlivesCall(mdi.base, in: function, apply: apply,
                            allowingUnmutatedClassPropertyUpTo: allowedApply)
      guard baseOk else { return false }
      cur = mdi.value
      continue
    default:
      break
    }
    break
  }
  let v = unwrapIdentity(cur)
  if let arg = v as? FunctionArgument {
    switch arg.ownership {
    case .guaranteed, .none:
      return true
    case .owned:
      return apply.operands.contains { $0.endsLifetime && unwrapIdentity($0.value) === arg }
    default:
      return false
    }
  }
  if let load = v as? LoadInst, load.loadOwnership == .copy {
    return addressOutlivesCallImmutably(load.address, loadedBy: load, in: function, apply: apply,
                                        allowingUnmutatedClassPropertyUpTo: allowedApply)
  }
  if let loadBorrow = v as? LoadBorrowInst {
    return addressOutlivesCallImmutably(loadBorrow.address, loadedBy: loadBorrow, in: function, apply: apply,
                                        allowingUnmutatedClassPropertyUpTo: allowedApply)
  }
  return false
}

/// Follows unconditional branches from `terminator`. At each block with
/// several predecessors whose instructions emit code, copies those
/// instructions into every predecessor, if they all branch there and the
/// instructions end the lifetimes of values defined outside the block.
private func unshareEpilogs(reachedFrom terminator: TermInst, _ context: FunctionPassContext) {
  var visited = BasicBlockSet(context)
  defer { visited.deinitialize() }
  var term = terminator
  while let br = term as? BranchInst, visited.insert(br.targetBlock) {
    let block = br.targetBlock
    if !block.hasSinglePredecessor {
      let cleanups = block.instructions.filter { !($0 is TermInst) && !$0.emitsNoMachineCode }
      if !cleanups.isEmpty {
        guard block.predecessors.allSatisfy({ $0.terminator is BranchInst }),
              cleanups.allSatisfy({ canCopy($0, intoPredecessorsOf: block) }) else {
          return
        }
        for pred in block.predecessors {
          for inst in cleanups {
            inst.copy(before: pred.terminator, context)
          }
        }
        for inst in cleanups {
          context.erase(instruction: inst)
        }
      }
    }
    term = block.terminator
  }
}

private func canCopy(_ inst: Instruction, intoPredecessorsOf block: BasicBlock) -> Bool {
  switch inst {
  case is DeallocStackInst, is DestroyValueInst, is DestroyAddrInst,
       is EndBorrowInst, is EndLifetimeInst, is DeallocBoxInst:
    return (inst as! UnaryInstruction).operand.value.parentBlock != block
  default:
    return false
  }
}

private func diagnose(blockingInstruction inst: Instruction, _ apply: FullApplySite,
                      _ context: FunctionPassContext) {
  let isDynamicAccessEnd = (inst as? EndAccessInst)?.beginAccess.enforcement == .dynamic
  if endsLifetime(inst) && !isDynamicAccessEnd {
    context.diagnosticEngine.diagnose(.become_borrows_caller_value, at: apply.location)
    context.diagnosticEngine.diagnose(.become_borrows_caller_value_hint, at: apply.location)
  } else {
    diagnoseCodeAfterCall(apply, context)
  }
}

private func diagnoseCodeAfterCall(_ apply: FullApplySite, _ context: FunctionPassContext) {
  context.diagnosticEngine.diagnose(.become_code_after_call, at: apply.location)
  context.diagnosticEngine.diagnose(.become_code_after_call_hint, at: apply.location)
}

/// The instructions from `start` up to the 'return' or 'throw' it reaches,
/// following unconditional branches. Returns nil if the path does not simply
/// fall through to a return or throw.
///
/// The instructions of a block that other paths also reach cannot be moved
/// for this path alone, so they must emit no code and are not returned.
private func tailPath(from start: Instruction, _ context: FunctionPassContext) -> [Instruction]? {
  var result: [Instruction] = []
  var visited = BasicBlockSet(context)
  defer { visited.deinitialize() }
  var inst = start
  var isShared = false
  while true {
    switch inst {
    case is ReturnInst, is ThrowInst, is ThrowAddrInst, is UnreachableInst:
      return result
    case let br as BranchInst:
      let target = br.targetBlock
      guard visited.insert(target) else {
        return nil
      }
      isShared = isShared || !target.hasSinglePredecessor
      inst = target.instructions.first!
    case is TermInst:
      return nil
    default:
      if isShared {
        if !inst.emitsNoMachineCode {
          return nil
        }
      } else {
        result.append(inst)
      }
      inst = inst.next!
    }
  }
}

private func endsLifetime(_ inst: Instruction) -> Bool {
  switch inst {
  case is DestroyValueInst, is DestroyAddrInst, is DeallocStackInst,
       is DeallocBoxInst, is EndBorrowInst, is EndAccessInst, is EndLifetimeInst:
    return true
  default:
    return false
  }
}

/// Whether `inst` ends a lifetime or scope that the call does not need, and so
/// can move to before the call.
private func isMovableLifetimeEnd(_ inst: Instruction, disjointFrom callRoots: Roots,
                                  _ context: FunctionPassContext) -> Bool {
  guard endsLifetime(inst) else {
    return false
  }
  let value: Value
  if let endAccess = inst as? EndAccessInst {
    if endAccess.beginAccess.enforcement == .dynamic {
      return false
    }
    value = endAccess.beginAccess.address
  } else {
    value = (inst as! UnaryInstruction).operand.value
  }
  var roots = Roots(context)
  defer { roots.deinitialize() }
  guard roots.collect(from: value, context) else {
    return false
  }
  return roots.isDisjoint(with: callRoots)
}

private func isSameLifetimeEnd(_ a: Instruction, _ b: Instruction) -> Bool {
  guard type(of: a) == type(of: b),
        let ua = a as? UnaryInstruction, let ub = b as? UnaryInstruction else {
    return false
  }
  return ua.operand.value === ub.operand.value
}

/// What a value depends on in the caller's frame: the owned values and
/// function arguments it is borrowed or derived from, and the storage it
/// points into.
private struct Roots {
  private(set) var values: Stack<Value>
  private var set: ValueSet

  init(_ context: FunctionPassContext) {
    values = Stack(context)
    set = ValueSet(context)
  }

  mutating func deinitialize() {
    values.deinitialize()
    set.deinitialize()
  }

  private mutating func insert(_ value: Value) {
    if set.insert(value) {
      values.push(value)
    }
  }

  func isDisjoint(with other: Roots) -> Bool {
    !values.contains { other.set.contains($0) }
  }

  /// Adds the roots of `value`. Returns false if they cannot be determined, in
  /// which case nothing may be moved across the call.
  mutating func collect(from value: Value, _ context: FunctionPassContext) -> Bool {
    var worklist = ValueWorklist(context)
    defer { worklist.deinitialize() }
    worklist.pushIfNotVisited(value)
    while let v = worklist.pop() {
      if v.type.isAddress {
        guard collectAddressRoot(of: v, &worklist) else {
          return false
        }
        continue
      }
      switch v.ownership {
      case .owned, .unowned:
        // An independent value: the call either consumes it or borrows it.
        insert(v)
      case .none:
        // A trivial value is independent of the frame unless it is a pointer
        // into the frame's storage.
        switch v {
        case let addressToPointer as AddressToPointerInst:
          worklist.pushIfNotVisited(addressToPointer.address)
        case let markDependence as MarkDependenceInst:
          worklist.pushIfNotVisited(markDependence.value)
          worklist.pushIfNotVisited(markDependence.base)
        default:
          if let forwarding = v.definingInstruction as? ForwardingInstruction {
            worklist.pushIfNotVisited(contentsOf: forwarding.forwardedOperands.values)
          }
        }
      case .guaranteed:
        for introducer in v.getBorrowIntroducers(context) {
          switch introducer {
          case .functionArgument(let arg):
            insert(arg)
          case .beginBorrow(let beginBorrow):
            worklist.pushIfNotVisited(beginBorrow.borrowedValue)
          case .loadBorrow(let loadBorrow):
            worklist.pushIfNotVisited(loadBorrow.address)
          default:
            return false
          }
        }
      }
    }
    return true
  }

  private mutating func collectAddressRoot(of address: Value, _ worklist: inout ValueWorklist) -> Bool {
    switch address.accessBase {
    case .stack(let allocStack):
      insert(allocStack)
    case .box(let projectBox):
      worklist.pushIfNotVisited(projectBox.box)
    case .argument(let arg):
      insert(arg)
    case .global, .pointer:
      // Global memory and memory reached through a pointer are not the frame's
      // to manage.
      break
    case .class(let refElementAddr):
      worklist.pushIfNotVisited(refElementAddr.instance)
    case .tail(let refTailAddr):
      worklist.pushIfNotVisited(refTailAddr.instance)
    case .storeBorrow(let storeBorrow):
      insert(storeBorrow.allocStack)
      worklist.pushIfNotVisited(storeBorrow.source)
    case .yield, .borrowMutateAccessor, .index, .unidentified:
      return false
    }
    return true
  }
}
