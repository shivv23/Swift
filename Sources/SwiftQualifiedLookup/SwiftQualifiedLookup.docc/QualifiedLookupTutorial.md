# Qualified Lookup Tutorial

This short tutorial shows a practical lookup flow for `A.B.member`.

## 1. Parse the source

```swift
import SwiftParser
import SwiftSyntax

var parser = Parser(sourceText)
let sourceFile = SourceFileSyntax.parse(from: &parser)
```

## 2. Build a lookup index

```swift
import SwiftQualifiedLookup

let lookup = QualifiedLookup(sourceFile: sourceFile)
```

`QualifiedLookup` builds a syntax index of type declarations, extensions, inheritance references, and members.

## 3. Run lookup at a member access

```swift
let memberAccess: MemberAccessExprSyntax = ...
let result = lookup.lookup(memberAccess: memberAccess)
```

`result.bases` describes resolved base symbols and type contexts.

`result.candidates` contains candidate declarations for the right-hand member name, including origin metadata:

- direct member
- extension member
- inherited member
- protocol requirement
- protocol extension member

## 4. Tune behavior with configuration

```swift
let result = lookup.lookup(
  memberAccess: memberAccess,
  configuration: QualifiedLookupConfiguration(
    includeInheritedMembers: true,
    includeExtensionMembers: true,
    includeProtocolRequirements: true,
    includeProtocolExtensionMembers: false,
    respectAccessControl: true
  )
)
```

Use configuration flags to narrow or widen the approximation depending on your tooling needs.
