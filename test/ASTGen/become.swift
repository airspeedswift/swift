// RUN: %empty-directory(%t)
// RUN: %target-swift-frontend-dump-parse -enable-experimental-feature BecomeStatements -enable-experimental-feature ParserASTGen \
// RUN:    | %sanitize-address > %t/astgen.ast
// RUN: %target-swift-frontend-dump-parse -enable-experimental-feature BecomeStatements \
// RUN:    | %sanitize-address > %t/cpp-parser.ast

// RUN: %diff -u %t/astgen.ast %t/cpp-parser.ast

// RUN: %target-run-simple-swift(-enable-experimental-feature BecomeStatements -enable-experimental-feature ParserASTGen) | %FileCheck %s

// REQUIRES: executable_test
// REQUIRES: swift_swift_parser
// REQUIRES: swift_feature_ParserASTGen
// REQUIRES: swift_feature_BecomeStatements

// rdar://116686158
// UNSUPPORTED: asan

// A 'become' statement parsed by the new parser lowers to the same AST as the
// C++ parser's, and still runs as a guaranteed tail call.

func become(_ n: Int) -> Int { n }

func countDown(_ n: Int) -> Int {
  if n == 0 { return become(7) }
  become countDown(n - 1)
}

func identifierUses() -> Int {
  var become = 1
  become += 1
  return become
}

// CHECK: 7
print(countDown(10_000_000))
// CHECK-NEXT: 2
print(identifierUses())
