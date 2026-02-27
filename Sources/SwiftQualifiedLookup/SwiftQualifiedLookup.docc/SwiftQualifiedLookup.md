# SwiftQualifiedLookup

Syntax-only qualified name lookup for Swift source trees.

## Overview

`SwiftQualifiedLookup` resolves member references such as `A.f` without invoking the Swift type checker. It is built on top of ``SwiftLexicalLookup``:

- Unqualified lexical lookup resolves the base (`A`) at the lookup site.
- Qualified lookup then collects candidate members (`f`) from:
  - direct members in the base declaration,
  - members in extensions,
  - inherited members,
  - protocol requirements and protocol extension members.

Results are intentionally conservative and syntax-driven. When full semantic information is unavailable, lookup may return extra candidates.

## Basic Usage

```swift
import SwiftParser
import SwiftQualifiedLookup
import SwiftSyntax

let source = """
struct A { static func f() {} }
func test() { A.f() }
"""

var parser = Parser(source)
let file = SourceFileSyntax.parse(from: &parser)
let lookup = QualifiedLookup(sourceFile: file)

let access = file.ancestorOrSelf { $0.as(MemberAccessExprSyntax.self) }!
let result = lookup.lookup(memberAccess: access)

for candidate in result.candidates {
  print(candidate.symbol.name, candidate.origin)
}
```

## Limitations

- No type-checker integration: inferred types and overload resolution are approximated.
- Module member lookup only tracks imported module names syntactically.
- Access control and protocol/default implementation behavior are best-effort.

## Topics

### Essentials

- ``QualifiedLookup``
- ``QualifiedLookupConfiguration``
- ``QualifiedLookupResult``
- ``QualifiedLookupCandidate``
- ``QualifiedLookupSymbol``
- ``TypeContext``
