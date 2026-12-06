// RUN: %batch-code-completion -enable-experimental-feature BecomeStatements

// REQUIRES: swift_feature_BecomeStatements

func callee(_ n: Int) -> Int { n }
func become(_ n: Int) -> Int { n }

func testAfterBecome(_ arg: Int) -> Int {
  become #^AFTER_BECOME^#
// AFTER_BECOME: Begin completions
// AFTER_BECOME-DAG: Decl[LocalVar]/Local/TypeRelation[Convertible]: arg[#Int#]; name=arg
// AFTER_BECOME-DAG: Decl[FreeFunction]/CurrModule/TypeRelation[Convertible]: callee({#(n): Int#})[#Int#]; name=callee(:)
// AFTER_BECOME-DAG: Decl[FreeFunction]/CurrModule/TypeRelation[Convertible]: become({#(n): Int#})[#Int#]; name=become(:)
}

func testAfterBecomeNewline(_ arg: Int) -> Int {
  become
    #^AFTER_BECOME_NEWLINE^#
// AFTER_BECOME_NEWLINE: Begin completions
// AFTER_BECOME_NEWLINE-DAG: Decl[LocalVar]/Local/TypeRelation[Convertible]: arg[#Int#]; name=arg
// AFTER_BECOME_NEWLINE-DAG: Decl[FreeFunction]/CurrModule/TypeRelation[Convertible]: callee({#(n): Int#})[#Int#]; name=callee(:)
}

func testStmtStart(_ arg: Int) -> Int {
  #^STMT_START^#
// STMT_START: Begin completions
// STMT_START-DAG: Keyword/None: become; name=become
// STMT_START-DAG: Keyword[return]/None: return; name=return
}

func testBecomeNoSpace(_ arg: Int) -> Int {
  become#^NO_SPACE^#
// NO_SPACE: Begin completions
// NO_SPACE-DAG: Decl[FreeFunction]/CurrModule/Flair[ArgLabels]/TypeRelation[Convertible]: ({#(n): Int#})[#Int#]; name=(:)
}

func testBecomeInMultiStmtClosure(_ arg: Int) -> Int {
  let fn: () -> Int = {
    let x = arg
    become #^IN_CLOSURE^#
  }
  return fn()
// IN_CLOSURE: Begin completions
// IN_CLOSURE-DAG: Decl[LocalVar]/Local/TypeRelation[Convertible]: x[#Int#]; name=x
// IN_CLOSURE-DAG: Decl[FreeFunction]/CurrModule/TypeRelation[Convertible]: callee({#(n): Int#})[#Int#]; name=callee(:)
}
