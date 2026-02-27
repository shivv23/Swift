//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

import SwiftSyntax

/// Kind of a type-level lookup context.
public enum TypeKind: String {
  case actor
  case `class`
  case `enum`
  case `protocol`
  case `struct`
  case unknown
}

/// A syntactic reference to another type.
public struct TypeReference {
  /// Referenced type name.
  public let name: String

  /// Syntax for the referenced type.
  public let typeSyntax: TypeSyntax

  /// Resolved declaration symbols for this reference.
  public let resolvedSymbols: [QualifiedLookupSymbol]
}

/// Member information contributed by an extension.
public struct ExtensionContext {
  /// The extension declaration.
  public let extensionDecl: ExtensionDeclSyntax

  /// Members introduced by this extension.
  public let members: [QualifiedLookupSymbol]
}

/// Description of a nominal/protocol type used during qualified lookup.
public struct TypeContext {
  /// Unqualified type name.
  public let name: String

  /// Fully-qualified type name components (for nested types).
  public let fullName: [String]

  /// Type kind.
  public let kind: TypeKind

  /// Decl node that introduced this type.
  public let declaration: DeclSyntax

  /// Direct members introduced in the declaration body.
  public let members: [QualifiedLookupSymbol]

  /// Syntactic inherited type references.
  public let inheritedTypes: [TypeReference]

  /// Syntactic conformance/protocol references.
  public let conformances: [TypeReference]

  /// Extension contexts associated with this type.
  public let extensions: [ExtensionContext]
}
