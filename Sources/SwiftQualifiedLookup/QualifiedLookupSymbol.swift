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

/// Access level inferred from declaration modifiers.
public enum QualifiedLookupAccessLevel: String {
  case `private`
  case fileprivate
  case `internal`
  case package
  case `public`
  case open
}

/// Whether a declaration can be looked up as an instance or type member.
public enum QualifiedLookupMemberKind: String {
  case type
  case instance
  case none
}

/// Symbol information used by qualified lookup.
public struct QualifiedLookupSymbol {
  /// Broad declaration category.
  public enum Kind: String {
    case actor
    case associatedType
    case `class`
    case deinitializer
    case `enum`
    case enumCase
    case function
    case genericParameter
    case implicit
    case initializer
    case macro
    case parameter
    case `protocol`
    case `struct`
    case subscriptDecl
    case typeAlias
    case variable
    case unknown
  }

  /// Symbol name (canonicalized where possible).
  public let name: String

  /// Symbol kind.
  public let kind: Kind

  /// Decl node that introduced this symbol, if available.
  public let declaration: DeclSyntax?

  /// Access level inferred from syntax modifiers.
  public let accessLevel: QualifiedLookupAccessLevel

  /// Whether the symbol is a type member, instance member, or neither.
  public let memberKind: QualifiedLookupMemberKind

  /// `true` if declaration has a `mutating` modifier.
  public let isMutating: Bool

  /// Source position where this symbol is introduced.
  public let position: AbsolutePosition

  internal let syntax: Syntax

  /// Decl syntax type of the originating symbol.
  public var syntaxNodeType: SyntaxProtocol.Type {
    syntax.syntaxNodeType
  }
}

internal extension QualifiedLookupSymbol {
  init(
    name: String,
    kind: Kind,
    declaration: DeclSyntax?,
    syntax: some SyntaxProtocol,
    accessLevel: QualifiedLookupAccessLevel,
    memberKind: QualifiedLookupMemberKind,
    isMutating: Bool,
    position: AbsolutePosition
  ) {
    self.name = name
    self.kind = kind
    self.declaration = declaration
    self.accessLevel = accessLevel
    self.memberKind = memberKind
    self.isMutating = isMutating
    self.position = position
    self.syntax = Syntax(syntax)
  }
}

internal func canonicalIdentifierName(_ token: TokenSyntax) -> String {
  Identifier(token)?.name ?? token.text
}

internal func accessLevel(of declaration: DeclSyntax?) -> QualifiedLookupAccessLevel {
  guard let declaration else {
    return .internal
  }
  return accessLevel(ofModifiers: declarationModifiers(of: declaration))
}

internal func accessLevel(ofModifiers modifiers: DeclModifierListSyntax?) -> QualifiedLookupAccessLevel {
  guard let modifiers else {
    return .internal
  }

  for modifier in modifiers {
    switch modifier.name.tokenKind {
    case .keyword(.private):
      return .private
    case .keyword(.fileprivate):
      return .fileprivate
    case .keyword(.internal):
      return .internal
    case .keyword(.package):
      return .package
    case .keyword(.public):
      return .public
    case .keyword(.open):
      return .open
    default:
      continue
    }
  }

  return .internal
}

internal func hasModifier(_ keyword: Keyword, in modifiers: DeclModifierListSyntax?) -> Bool {
  modifiers?.contains(where: { $0.name.tokenKind == .keyword(keyword) }) ?? false
}

internal func declarationModifiers(of declaration: DeclSyntax) -> DeclModifierListSyntax? {
  switch declaration.as(SyntaxEnum.self) {
  case .actorDecl(let actorDecl):
    return actorDecl.modifiers
  case .associatedTypeDecl(let associatedTypeDecl):
    return associatedTypeDecl.modifiers
  case .classDecl(let classDecl):
    return classDecl.modifiers
  case .deinitializerDecl(let deinitializerDecl):
    return deinitializerDecl.modifiers
  case .enumDecl(let enumDecl):
    return enumDecl.modifiers
  case .enumCaseDecl(let enumCaseDecl):
    return enumCaseDecl.modifiers
  case .extensionDecl(let extensionDecl):
    return extensionDecl.modifiers
  case .functionDecl(let functionDecl):
    return functionDecl.modifiers
  case .initializerDecl(let initializerDecl):
    return initializerDecl.modifiers
  case .macroDecl(let macroDecl):
    return macroDecl.modifiers
  case .protocolDecl(let protocolDecl):
    return protocolDecl.modifiers
  case .structDecl(let structDecl):
    return structDecl.modifiers
  case .subscriptDecl(let subscriptDecl):
    return subscriptDecl.modifiers
  case .typeAliasDecl(let typeAliasDecl):
    return typeAliasDecl.modifiers
  case .variableDecl(let variableDecl):
    return variableDecl.modifiers
  default:
    return nil
  }
}
