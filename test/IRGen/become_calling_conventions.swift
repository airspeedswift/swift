// RUN: %target-swift-frontend -emit-ir -O -enable-experimental-feature BecomeStatements -module-name bcc %s | %FileCheck %s
// RUN: %if CPU=arm64 %{ %target-swift-frontend -S -O -enable-experimental-feature BecomeStatements -module-name bcc %s | %FileCheck --check-prefix=ASM %s %}

// REQUIRES: swift_feature_BecomeStatements
// REQUIRES: CPU=arm64 || CPU=x86_64

// 1. Closure-compiled instruction with '@callingConvention(tail)':
//    borrowed +0 context, no swift_retain/swift_release, ends in indirect 'br'.
public final class Box {
  public let k: Int
  public init(_ k: Int) { self.k = k }
}
public final class Program {
  public var code: [Inst] = []
  public init() {}
}
public typealias Inst = @callingConvention(tail) (Program, Int, Int, Int) -> Int

// CHECK-LABEL: define {{.*}}swifttailcc i{{[0-9]+}} @"$s3bcc7makeAddySiAA7ProgramC_S3itYvtcAA3BoxCFSiAD_S3itYvtcfU_"(
// CHECK-NOT: @swift_retain
// CHECK-NOT: @swift_release
// CHECK: musttail call swifttailcc i{{[0-9]+}} %{{.*}}(
// CHECK-NEXT: ret i{{[0-9]+}}

// CHECK-LABEL: define {{.*}}swifttailcc i{{[0-9]+}} @"$s3bcc7makeAddySiAA7ProgramC_S3itYvtcAA3BoxCFSiAD_S3itYvtcfU_TA"(
// CHECK: musttail call swifttailcc i{{[0-9]+}} @"$s3bcc7makeAddySiAA7ProgramC_S3itYvtcAA3BoxCFSiAD_S3itYvtcfU_"(

// ASM-LABEL: _$s3bcc7makeAddySiAA7ProgramC_S3itYvtcAA3BoxCFSiAD_S3itYvtcfU_:
// ASM-NOT: _swift_retain
// ASM-NOT: _swift_release
// ASM: br x
// ASM: .cfi_endproc
public func makeAdd(_ box: Box) -> Inst {
  { prog, pc, acc, counter in
    become prog.code[pc + 1](prog, pc + 1, acc &+ box.k, counter)
  }
}

// 2. Ten-argument '@callingConvention(preserveNone)' handler:
//    all ten arguments in registers, no stack spills on fast path, ends in 'br'.
public typealias PNHandler =
    @callingConvention(preserveNone) @convention(thin)
    (Int, Int, UnsafeRawPointer, Int, Int, Int, Int, Int, Int, Int) -> Int

// CHECK-LABEL: define {{.*}}preserve_nonecc i{{[0-9]+}} @"$s3bcc6pnStepyS2i_SiSVS7itYvpF"(
// CHECK: musttail call preserve_nonecc i{{[0-9]+}} %{{.*}}(
// CHECK-NEXT: ret i{{[0-9]+}}

// ASM-LABEL: _$s3bcc6pnStepyS2i_SiSVS7itYvpF:
// ASM-NOT: stp
// ASM-NOT: str
// ASM: br x
// ASM: .cfi_endproc
@callingConvention(preserveNone) @inline(never)
public func pnStep(
  _ n: Int, _ acc: Int, _ table: UnsafeRawPointer,
  _ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int, _ f: Int, _ g: Int
) -> Int {
  let next = table.load(fromByteOffset: (n == 1 ? 1 : 0) &* 8, as: PNHandler.self)
  become next(n &- 1, acc &+ a, table, a, b, c, d, e, f, g)
}

// 3. Closure-compiled '@callingConvention(preserveNone)' with immutable 'let code':
//    zero swift_retain/swift_release, ends in indirect 'br'.
public final class PNProgram {
  public let code: [PNInst]
  public init(_ code: [PNInst]) { self.code = code }
}
public typealias PNInst = @callingConvention(preserveNone) (PNProgram, Int, Int, Int) -> Int

// ASM-LABEL: _$s3bcc9makePNAddySiAA9PNProgramC_S3itYvpcSiFSiAD_S3itYvpcfU_:
// ASM-NOT: _swift_retain
// ASM-NOT: _swift_release
// ASM: br x
// ASM: .cfi_endproc
public func makePNAdd(_ k: Int) -> PNInst {
  { prog, pc, acc, counter in
    become prog.code[pc + 1](prog, pc + 1, acc &+ k, counter)
  }
}

// 4. Preserve-none variant that keeps X19-X24 for an enclosing interpreter frame.
// CHECK-LABEL: define {{.*}}preserve_nonecc i{{[0-9]+}} @"$s3bcc10pnKeepStepyS2iYvkF"(
// CHECK-SAME: #[[KEEP_ATTR:[0-9]+]]
@callingConvention(preserveNoneKeepX19X24) @inline(never)
public func pnKeepStep(_ n: Int) -> Int { n }

// CHECK: attributes #[[KEEP_ATTR]] = {{.*}}"aarch64-preserve-none-keep-x19-x24"
