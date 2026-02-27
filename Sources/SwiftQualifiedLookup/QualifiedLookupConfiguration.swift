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

/// Configuration for syntax-only qualified lookup.
public struct QualifiedLookupConfiguration {
  /// Include members available through inheritance.
  public var includeInheritedMembers: Bool

  /// Include members added in extensions.
  public var includeExtensionMembers: Bool

  /// Include protocol requirement members from conformances.
  public var includeProtocolRequirements: Bool

  /// Include members from protocol extensions.
  public var includeProtocolExtensionMembers: Bool

  /// Respect access-control modifiers (`private`, `fileprivate`, ...).
  public var respectAccessControl: Bool

  public init(
    includeInheritedMembers: Bool = true,
    includeExtensionMembers: Bool = true,
    includeProtocolRequirements: Bool = true,
    includeProtocolExtensionMembers: Bool = true,
    respectAccessControl: Bool = true
  ) {
    self.includeInheritedMembers = includeInheritedMembers
    self.includeExtensionMembers = includeExtensionMembers
    self.includeProtocolRequirements = includeProtocolRequirements
    self.includeProtocolExtensionMembers = includeProtocolExtensionMembers
    self.respectAccessControl = respectAccessControl
  }
}

/// Category of a resolved qualified-lookup base.
public enum QualifiedLookupBaseKind: String {
  case type
  case instance
  case module
  case unresolved
}

/// Resolved base information for a qualified lookup (`base.member`).
public struct QualifiedLookupBase {
  /// Base name.
  public let name: String

  /// Resolved base category.
  public let kind: QualifiedLookupBaseKind

  /// Symbol that introduced the base, if available.
  public let symbol: QualifiedLookupSymbol?

  /// Type contexts associated with the base.
  public let typeContexts: [TypeContext]
}

/// Origin of a qualified lookup candidate.
public enum QualifiedLookupCandidateOrigin: String {
  case directMember
  case extensionMember
  case inheritedMember
  case protocolRequirement
  case protocolExtensionMember
}

/// Candidate declaration returned by qualified lookup.
public struct QualifiedLookupCandidate {
  /// Candidate symbol.
  public let symbol: QualifiedLookupSymbol

  /// The type being queried as the base.
  public let baseType: TypeContext

  /// The type that directly declares this symbol.
  public let declaringType: TypeContext

  /// How this candidate became visible from `baseType`.
  public let origin: QualifiedLookupCandidateOrigin
}

/// Result of a qualified member lookup operation.
public struct QualifiedLookupResult {
  /// Resolved base symbols and type contexts.
  public let bases: [QualifiedLookupBase]

  /// Matched member candidates.
  public let candidates: [QualifiedLookupCandidate]
}
