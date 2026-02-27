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

import SwiftLexicalLookup
import SwiftSyntax

/// Syntax-only qualified lookup (`base.member`) for Swift syntax trees.
public struct QualifiedLookup {
  /// Root source file used as the lookup index.
  public let sourceFile: SourceFileSyntax

  /// Configuration used for unqualified base lookup.
  public let lexicalLookupConfig: LookupConfig

  private let index: QualifiedLookupIndex

  public init(
    sourceFile: SourceFileSyntax,
    lexicalLookupConfig: LookupConfig = LookupConfig()
  ) {
    self.sourceFile = sourceFile
    self.lexicalLookupConfig = lexicalLookupConfig
    self.index = QualifiedLookupIndex(sourceFile: sourceFile)
  }

  /// Performs qualified lookup for a member access expression.
  ///
  /// Example:
  /// ```swift
  /// A.f
  /// ```
  /// The result includes resolved base types for `A` and candidates for `f`.
  public func lookup(
    memberAccess: MemberAccessExprSyntax,
    configuration: QualifiedLookupConfiguration = QualifiedLookupConfiguration()
  ) -> QualifiedLookupResult {
    guard let base = memberAccess.base else {
      return QualifiedLookupResult(bases: [], candidates: [])
    }

    return lookup(
      base: base,
      memberName: memberAccess.declName.baseName,
      at: memberAccess,
      configuration: configuration
    )
  }

  /// Performs qualified lookup for explicit base/member syntax.
  public func lookup(
    base: ExprSyntax,
    memberName: TokenSyntax,
    at lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration = QualifiedLookupConfiguration()
  ) -> QualifiedLookupResult {
    lookup(
      base: base,
      memberName: canonicalIdentifierName(memberName),
      lookupSite: Syntax(lookupSite),
      configuration: configuration
    )
  }

  /// Returns type context metadata for a specific type declaration.
  public func typeContext(of declaration: some DeclSyntaxProtocol) -> TypeContext? {
    guard let indexedType = index.typeContextsByID[declaration.id] else {
      return nil
    }
    var cache: [SyntaxIdentifier: TypeContext] = [:]
    return publicTypeContext(indexedType, lookupSite: declaration, cache: &cache)
  }

  private func lookup(
    base: ExprSyntax,
    memberName: String,
    lookupSite: Syntax,
    configuration: QualifiedLookupConfiguration
  ) -> QualifiedLookupResult {
    var resolvedBases = resolveBaseExpression(base, lookupSite: lookupSite)
    if resolvedBases.isEmpty {
      resolvedBases = [
        IndexedBase(
          name: base.trimmedDescription,
          kind: .unresolved,
          symbol: nil,
          typeContexts: []
        )
      ]
    }

    var contextCache: [SyntaxIdentifier: TypeContext] = [:]
    let publicBases = resolvedBases.map { base in
      QualifiedLookupBase(
        name: base.name,
        kind: base.kind,
        symbol: base.symbol,
        typeContexts: base.typeContexts.map { publicTypeContext($0, lookupSite: lookupSite, cache: &contextCache) }
      )
    }

    var allCandidates: [IndexedCandidate] = []
    for resolvedBase in resolvedBases {
      let requestedMemberKind: QualifiedLookupMemberKind
      switch resolvedBase.kind {
      case .type:
        requestedMemberKind = .type
      case .instance:
        requestedMemberKind = .instance
      case .module, .unresolved:
        continue
      }

      for typeContext in resolvedBase.typeContexts {
        allCandidates += collectCandidates(
          memberName: memberName,
          in: typeContext,
          baseType: typeContext,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration
        )
      }
    }

    var seenCandidateIDs: Set<CandidateIdentity> = []
    let publicCandidates = allCandidates.compactMap { candidate -> QualifiedLookupCandidate? in
      let identity = CandidateIdentity(
        symbolID: candidate.symbol.syntax.id,
        symbolName: candidate.symbol.name,
        baseID: candidate.baseType.declaration.id
      )
      guard seenCandidateIDs.insert(identity).inserted else {
        return nil
      }
      return QualifiedLookupCandidate(
        symbol: candidate.symbol,
        baseType: publicTypeContext(candidate.baseType, lookupSite: lookupSite, cache: &contextCache),
        declaringType: publicTypeContext(candidate.declaringType, lookupSite: lookupSite, cache: &contextCache),
        origin: candidate.origin
      )
    }

    return QualifiedLookupResult(bases: publicBases, candidates: publicCandidates)
  }

  private func resolveBaseExpression(
    _ expression: ExprSyntax,
    lookupSite: Syntax
  ) -> [IndexedBase] {
    if let declReference = expression.as(DeclReferenceExprSyntax.self) {
      return resolveDeclReferenceBase(declReference)
    }

    if let memberAccess = expression.as(MemberAccessExprSyntax.self) {
      return resolveMemberAccessBase(memberAccess, lookupSite: lookupSite)
    }

    if let genericSpecialization = expression.as(GenericSpecializationExprSyntax.self) {
      return resolveBaseExpression(genericSpecialization.expression, lookupSite: lookupSite)
    }

    if let optionalChaining = expression.as(OptionalChainingExprSyntax.self) {
      return resolveBaseExpression(optionalChaining.expression, lookupSite: lookupSite)
    }

    if let forceUnwrap = expression.as(ForceUnwrapExprSyntax.self) {
      return resolveBaseExpression(forceUnwrap.expression, lookupSite: lookupSite)
    }

    if let awaitExpr = expression.as(AwaitExprSyntax.self) {
      return resolveBaseExpression(awaitExpr.expression, lookupSite: lookupSite)
    }

    if let tryExpr = expression.as(TryExprSyntax.self) {
      return resolveBaseExpression(tryExpr.expression, lookupSite: lookupSite)
    }

    return []
  }

  private func resolveDeclReferenceBase(
    _ declReference: DeclReferenceExprSyntax
  ) -> [IndexedBase] {
    let baseToken = declReference.baseName
    let baseName = canonicalIdentifierName(baseToken)

    var resolved: [IndexedBase] = []
    if let identifier = Identifier(baseToken) {
      let lexicalResults = baseToken.lookup(identifier, with: lexicalLookupConfig)
      for result in lexicalResults {
        for name in result.names {
          resolved += resolveBase(from: name, lookupSite: baseToken)
        }
      }
    }

    if resolved.isEmpty, index.importedModules.contains(baseName) {
      resolved.append(
        IndexedBase(
          name: baseName,
          kind: .module,
          symbol: nil,
          typeContexts: []
        )
      )
    }

    return uniqueBases(resolved)
  }

  private func resolveMemberAccessBase(
    _ memberAccess: MemberAccessExprSyntax,
    lookupSite: Syntax
  ) -> [IndexedBase] {
    guard let base = memberAccess.base else {
      return []
    }

    let intermediateBases = resolveBaseExpression(base, lookupSite: lookupSite)
    let memberName = canonicalIdentifierName(memberAccess.declName.baseName)
    var resolved: [IndexedBase] = []

    for intermediateBase in intermediateBases {
      let requestedMemberKind: QualifiedLookupMemberKind
      switch intermediateBase.kind {
      case .type:
        requestedMemberKind = .type
      case .instance:
        requestedMemberKind = .instance
      case .module, .unresolved:
        continue
      }

      for typeContext in intermediateBase.typeContexts {
        let candidates = collectCandidates(
          memberName: memberName,
          in: typeContext,
          baseType: typeContext,
          requestedMemberKind: requestedMemberKind,
          lookupSite: memberAccess,
          configuration: QualifiedLookupConfiguration()
        )

        for candidate in candidates {
          let nextTypeContexts = typeContexts(from: candidate.symbol)
          guard !nextTypeContexts.isEmpty else {
            continue
          }

          let nextBaseKind: QualifiedLookupBaseKind =
            candidate.symbol.memberKind == .type ? .type : .instance

          resolved.append(
            IndexedBase(
              name: candidate.symbol.name,
              kind: nextBaseKind,
              symbol: candidate.symbol,
              typeContexts: nextTypeContexts
            )
          )
        }
      }
    }

    return uniqueBases(resolved)
  }

  private func resolveBase(
    from lookupName: LookupName,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedBase] {
    switch lookupName {
    case .declaration(let syntax):
      guard let declaration = syntax.as(DeclSyntax.self) else {
        return []
      }
      return resolveBase(fromDeclaration: declaration, fallbackSyntax: syntax)
    case .identifier(let syntax, _):
      return resolveBase(fromIdentifierSyntax: syntax)
    case .implicit(let implicitDecl):
      return resolveBase(fromImplicitDecl: implicitDecl)
    case .equivalentNames(let names):
      return uniqueBases(
        names.flatMap { name in
          resolveBase(from: name, lookupSite: lookupSite)
        }
      )
    }
  }

  private func resolveBase(
    fromDeclaration declaration: DeclSyntax,
    fallbackSyntax: Syntax
  ) -> [IndexedBase] {
    if let context = index.typeContextsByID[declaration.id] {
      let symbol = symbols(from: declaration, defaultMemberKind: .type).first
      return [IndexedBase(name: context.name, kind: .type, symbol: symbol, typeContexts: [context])]
    }

    if let typeAliasDecl = declaration.as(TypeAliasDeclSyntax.self) {
      let contexts = resolveTypeSyntax(typeAliasDecl.initializer.value, lookupSite: typeAliasDecl)
      let symbol = symbols(from: declaration, defaultMemberKind: .type).first
      return [IndexedBase(name: canonicalIdentifierName(typeAliasDecl.name), kind: .type, symbol: symbol, typeContexts: contexts)]
    }

    if let variableDecl = declaration.as(VariableDeclSyntax.self) {
      guard let firstBinding = variableDecl.bindings.first else {
        return []
      }
      let baseName = collectIdentifierTokens(from: firstBinding.pattern).first.map(canonicalIdentifierName) ?? fallbackSyntax.trimmedDescription
      let symbol =
        symbols(from: declaration, defaultMemberKind: .none)
        .first { $0.name == baseName }
        ?? symbols(from: declaration, defaultMemberKind: .none).first
      let contexts =
        firstBinding.typeAnnotation.map { resolveTypeSyntax($0.type, lookupSite: firstBinding) }
        ?? (firstBinding.initializer.map { inferTypeContexts(from: $0.value) } ?? [])
      return [IndexedBase(name: baseName, kind: .instance, symbol: symbol, typeContexts: contexts)]
    }

    return []
  }

  private func resolveBase(
    fromIdentifierSyntax syntax: Syntax
  ) -> [IndexedBase] {
    if let genericParameter = syntax.as(GenericParameterSyntax.self) {
      let contexts = resolveGenericParameter(genericParameter)
      let symbol = symbol(fromGenericParameter: genericParameter)
      return [IndexedBase(name: canonicalIdentifierName(genericParameter.name), kind: .type, symbol: symbol, typeContexts: contexts)]
    }

    if let parameter = syntax.as(FunctionParameterSyntax.self) {
      let name = canonicalIdentifierName(parameter.secondName ?? parameter.firstName)
      let contexts = resolveTypeSyntax(parameter.type, lookupSite: parameter)
      let symbol = symbol(fromFunctionParameter: parameter)
      return [IndexedBase(name: name, kind: .instance, symbol: symbol, typeContexts: contexts)]
    }

    if let closureParameter = syntax.as(ClosureParameterSyntax.self),
      let parameterType = closureParameter.type
    {
      let name = canonicalIdentifierName(closureParameter.secondName ?? closureParameter.firstName)
      let symbol = symbol(fromClosureParameter: closureParameter)
      return [
        IndexedBase(
          name: name,
          kind: .instance,
          symbol: symbol,
          typeContexts: resolveTypeSyntax(parameterType, lookupSite: closureParameter)
        )
      ]
    }

    if let accessorParameter = syntax.as(AccessorParametersSyntax.self) {
      let symbol = symbol(fromAccessorParameter: accessorParameter)
      return [
        IndexedBase(
          name: canonicalIdentifierName(accessorParameter.name),
          kind: .instance,
          symbol: symbol,
          typeContexts: resolveTypeSyntax(accessorParameter.type, lookupSite: accessorParameter)
        )
      ]
    }

    if let identifierPattern = syntax.as(IdentifierPatternSyntax.self) {
      return resolveBase(fromIdentifierPattern: identifierPattern)
    }

    return []
  }

  private func resolveBase(
    fromIdentifierPattern identifierPattern: IdentifierPatternSyntax
  ) -> [IndexedBase] {
    let name = canonicalIdentifierName(identifierPattern.identifier)
    guard let binding = identifierPattern.parent?.as(PatternBindingSyntax.self) else {
      return []
    }
    let variableDecl = binding.ancestorOrSelf(mapping: { $0.as(VariableDeclSyntax.self) })
    let symbol = symbol(
      fromIdentifierPattern: identifierPattern,
      variableDecl: variableDecl
    )

    let contexts =
      binding.typeAnnotation.map { resolveTypeSyntax($0.type, lookupSite: $0) }
      ?? (binding.initializer.map { inferTypeContexts(from: $0.value) } ?? [])

    return [IndexedBase(name: name, kind: .instance, symbol: symbol, typeContexts: contexts)]
  }

  private func resolveBase(fromImplicitDecl implicitDecl: ImplicitDecl) -> [IndexedBase] {
    switch implicitDecl {
    case .self(let declaration):
      let contexts = enclosingTypeContexts(of: declaration)
      let symbol = QualifiedLookupSymbol(
        name: "self",
        kind: .implicit,
        declaration: declaration,
        syntax: declaration,
        accessLevel: accessLevel(of: declaration),
        memberKind: .none,
        isMutating: false,
        position: implicitDecl.position
      )
      return [IndexedBase(name: "self", kind: .instance, symbol: symbol, typeContexts: contexts)]
    case .Self(let declaration):
      let contexts = enclosingTypeContexts(of: declaration)
      let symbol = QualifiedLookupSymbol(
        name: "Self",
        kind: .implicit,
        declaration: declaration,
        syntax: declaration,
        accessLevel: accessLevel(of: declaration),
        memberKind: .none,
        isMutating: false,
        position: implicitDecl.position
      )
      return [IndexedBase(name: "Self", kind: .type, symbol: symbol, typeContexts: contexts)]
    case .error, .newValue, .oldValue:
      return []
    }
  }

  private func inferTypeContexts(from initializerExpression: ExprSyntax) -> [IndexedTypeContext] {
    if let functionCall = initializerExpression.as(FunctionCallExprSyntax.self) {
      return uniqueTypeContexts(
        resolveBaseExpression(functionCall.calledExpression, lookupSite: functionCall).flatMap(\.typeContexts)
      )
    }
    if let declReference = initializerExpression.as(DeclReferenceExprSyntax.self) {
      return uniqueTypeContexts(resolveDeclReferenceBase(declReference).flatMap(\.typeContexts))
    }
    if let memberAccess = initializerExpression.as(MemberAccessExprSyntax.self) {
      return uniqueTypeContexts(resolveMemberAccessBase(memberAccess, lookupSite: memberAccess).flatMap(\.typeContexts))
    }
    if let genericSpecialization = initializerExpression.as(GenericSpecializationExprSyntax.self) {
      return inferTypeContexts(from: genericSpecialization.expression)
    }
    return []
  }

  private func collectCandidates(
    memberName: String,
    in typeContext: IndexedTypeContext,
    baseType: IndexedTypeContext,
    requestedMemberKind: QualifiedLookupMemberKind,
    lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration
  ) -> [IndexedCandidate] {
    var results: [IndexedCandidate] = []
    var seenIdentities: Set<CandidateIdentity> = []

    appendCandidates(
      symbols: typeContext.members,
      origin: .directMember,
      declaringType: typeContext,
      baseType: baseType,
      memberName: memberName,
      requestedMemberKind: requestedMemberKind,
      lookupSite: lookupSite,
      configuration: configuration,
      seen: &seenIdentities,
      results: &results
    )

    if configuration.includeExtensionMembers {
      for extensionContext in matchingExtensions(for: typeContext) {
        appendCandidates(
          symbols: extensionContext.members,
          origin: .extensionMember,
          declaringType: typeContext,
          baseType: baseType,
          memberName: memberName,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration,
          seen: &seenIdentities,
          results: &results
        )
      }
    }

    if configuration.includeInheritedMembers {
      var visitedInheritedTypes: Set<SyntaxIdentifier> = []
      collectInheritedCandidates(
        from: typeContext,
        baseType: baseType,
        memberName: memberName,
        requestedMemberKind: requestedMemberKind,
        lookupSite: lookupSite,
        configuration: configuration,
        visited: &visitedInheritedTypes,
        seen: &seenIdentities,
        results: &results
      )
    }

    if configuration.includeProtocolRequirements || configuration.includeProtocolExtensionMembers {
      var visitedProtocolContexts: Set<SyntaxIdentifier> = []
      var visitedConformanceTypes: Set<SyntaxIdentifier> = []
      collectProtocolCandidates(
        from: typeContext,
        baseType: baseType,
        memberName: memberName,
        requestedMemberKind: requestedMemberKind,
        lookupSite: lookupSite,
        configuration: configuration,
        visitedProtocols: &visitedProtocolContexts,
        visitedTypes: &visitedConformanceTypes,
        seen: &seenIdentities,
        results: &results
      )
    }

    return results
  }

  private func collectInheritedCandidates(
    from typeContext: IndexedTypeContext,
    baseType: IndexedTypeContext,
    memberName: String,
    requestedMemberKind: QualifiedLookupMemberKind,
    lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration,
    visited: inout Set<SyntaxIdentifier>,
    seen: inout Set<CandidateIdentity>,
    results: inout [IndexedCandidate]
  ) {
    for inheritedType in resolveInheritedTypes(of: typeContext, lookupSite: lookupSite) {
      guard visited.insert(inheritedType.declaration.id).inserted else {
        continue
      }

      appendCandidates(
        symbols: inheritedType.members,
        origin: .inheritedMember,
        declaringType: inheritedType,
        baseType: baseType,
        memberName: memberName,
        requestedMemberKind: requestedMemberKind,
        lookupSite: lookupSite,
        configuration: configuration,
        seen: &seen,
        results: &results
      )

      if configuration.includeExtensionMembers {
        for extensionContext in matchingExtensions(for: inheritedType) {
          appendCandidates(
            symbols: extensionContext.members,
            origin: .inheritedMember,
            declaringType: inheritedType,
            baseType: baseType,
            memberName: memberName,
            requestedMemberKind: requestedMemberKind,
            lookupSite: lookupSite,
            configuration: configuration,
            seen: &seen,
            results: &results
          )
        }
      }

      collectInheritedCandidates(
        from: inheritedType,
        baseType: baseType,
        memberName: memberName,
        requestedMemberKind: requestedMemberKind,
        lookupSite: lookupSite,
        configuration: configuration,
        visited: &visited,
        seen: &seen,
        results: &results
      )
    }
  }

  private func collectProtocolCandidates(
    from typeContext: IndexedTypeContext,
    baseType: IndexedTypeContext,
    memberName: String,
    requestedMemberKind: QualifiedLookupMemberKind,
    lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration,
    visitedProtocols: inout Set<SyntaxIdentifier>,
    visitedTypes: inout Set<SyntaxIdentifier>,
    seen: inout Set<CandidateIdentity>,
    results: inout [IndexedCandidate]
  ) {
    guard visitedTypes.insert(typeContext.declaration.id).inserted else {
      return
    }

    let conformanceReferences = allConformanceReferences(for: typeContext, includeExtensionConformances: configuration.includeExtensionMembers)
    for reference in conformanceReferences {
      for protocolContext in resolveTypeReference(reference, lookupSite: lookupSite) where protocolContext.kind == .protocol {
        visitProtocolContext(
          protocolContext,
          baseType: baseType,
          memberName: memberName,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration,
          visitedProtocols: &visitedProtocols,
          seen: &seen,
          results: &results
        )
      }
    }

    if configuration.includeInheritedMembers {
      for inheritedType in resolveInheritedTypes(of: typeContext, lookupSite: lookupSite) {
        collectProtocolCandidates(
          from: inheritedType,
          baseType: baseType,
          memberName: memberName,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration,
          visitedProtocols: &visitedProtocols,
          visitedTypes: &visitedTypes,
          seen: &seen,
          results: &results
        )
      }
    }
  }

  private func visitProtocolContext(
    _ protocolContext: IndexedTypeContext,
    baseType: IndexedTypeContext,
    memberName: String,
    requestedMemberKind: QualifiedLookupMemberKind,
    lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration,
    visitedProtocols: inout Set<SyntaxIdentifier>,
    seen: inout Set<CandidateIdentity>,
    results: inout [IndexedCandidate]
  ) {
    guard visitedProtocols.insert(protocolContext.declaration.id).inserted else {
      return
    }

    if configuration.includeProtocolRequirements {
      appendCandidates(
        symbols: protocolContext.members,
        origin: .protocolRequirement,
        declaringType: protocolContext,
        baseType: baseType,
        memberName: memberName,
        requestedMemberKind: requestedMemberKind,
        lookupSite: lookupSite,
        configuration: configuration,
        seen: &seen,
        results: &results
      )
    }

    if configuration.includeProtocolExtensionMembers {
      for extensionContext in matchingExtensions(for: protocolContext) {
        appendCandidates(
          symbols: extensionContext.members,
          origin: .protocolExtensionMember,
          declaringType: protocolContext,
          baseType: baseType,
          memberName: memberName,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration,
          seen: &seen,
          results: &results
        )
      }
    }

    let inheritedProtocolReferences = protocolContext.inheritedTypes + protocolContext.conformances
    for reference in inheritedProtocolReferences {
      for inheritedProtocol in resolveTypeReference(reference, lookupSite: lookupSite) where inheritedProtocol.kind == .protocol {
        visitProtocolContext(
          inheritedProtocol,
          baseType: baseType,
          memberName: memberName,
          requestedMemberKind: requestedMemberKind,
          lookupSite: lookupSite,
          configuration: configuration,
          visitedProtocols: &visitedProtocols,
          seen: &seen,
          results: &results
        )
      }
    }
  }

  private func appendCandidates(
    symbols: [QualifiedLookupSymbol],
    origin: QualifiedLookupCandidateOrigin,
    declaringType: IndexedTypeContext,
    baseType: IndexedTypeContext,
    memberName: String,
    requestedMemberKind: QualifiedLookupMemberKind,
    lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration,
    seen: inout Set<CandidateIdentity>,
    results: inout [IndexedCandidate]
  ) {
    for symbol in symbols where symbol.name == memberName {
      guard memberKindMatches(symbol.memberKind, requested: requestedMemberKind) else {
        continue
      }
      guard isVisible(symbol, from: lookupSite, configuration: configuration) else {
        continue
      }
      let identity = CandidateIdentity(
        symbolID: symbol.syntax.id,
        symbolName: symbol.name,
        baseID: baseType.declaration.id
      )
      guard seen.insert(identity).inserted else {
        continue
      }

      results.append(
        IndexedCandidate(
          symbol: symbol,
          origin: origin,
          declaringType: declaringType,
          baseType: baseType
        )
      )
    }
  }

  private func memberKindMatches(
    _ symbolMemberKind: QualifiedLookupMemberKind,
    requested: QualifiedLookupMemberKind
  ) -> Bool {
    switch requested {
    case .type:
      return symbolMemberKind == .type || symbolMemberKind == .none
    case .instance:
      return symbolMemberKind == .instance || symbolMemberKind == .none
    case .none:
      return true
    }
  }

  private func isVisible(
    _ symbol: QualifiedLookupSymbol,
    from lookupSite: some SyntaxProtocol,
    configuration: QualifiedLookupConfiguration
  ) -> Bool {
    guard configuration.respectAccessControl else {
      return true
    }

    switch symbol.accessLevel {
    case .open, .public, .internal, .package:
      return true
    case .fileprivate:
      guard let declaration = symbol.declaration else {
        return true
      }
      return declaration.root.id == lookupSite.root.id
    case .private:
      guard let declaration = symbol.declaration else {
        return true
      }
      guard declaration.root.id == lookupSite.root.id else {
        return false
      }

      guard let owner = privateScopeOwner(of: declaration) else {
        return true
      }

      if hasAncestorOrSelf(lookupSite, withID: owner.id) {
        return true
      }

      guard let ownerTypeContext = enclosingTypeContext(of: owner),
        let lookupTypeContext = enclosingTypeContext(of: lookupSite)
      else {
        return false
      }

      return ownerTypeContext.declaration.id == lookupTypeContext.declaration.id
    }
  }

  private func privateScopeOwner(of declaration: DeclSyntax) -> Syntax? {
    var current = declaration.parent
    while let syntax = current {
      if syntax.as(DeclSyntax.self) != nil || syntax.as(SourceFileSyntax.self) != nil {
        return syntax
      }
      current = syntax.parent
    }
    return nil
  }

  private func hasAncestorOrSelf(_ syntax: some SyntaxProtocol, withID id: SyntaxIdentifier) -> Bool {
    var current: Syntax? = Syntax(syntax)
    while let node = current {
      if node.id == id {
        return true
      }
      current = node.parent
    }
    return false
  }

  private func enclosingTypeContext(of syntax: some SyntaxProtocol) -> IndexedTypeContext? {
    var current: Syntax? = Syntax(syntax)
    while let node = current {
      if let declaration = node.as(DeclSyntax.self), let typeContext = index.typeContextsByID[declaration.id] {
        return typeContext
      }
      if let extensionDecl = node.as(ExtensionDeclSyntax.self) {
        return resolveExtensionTargetContexts(extensionDecl).first
      }
      current = node.parent
    }
    return nil
  }

  private func enclosingTypeContexts(of syntax: some SyntaxProtocol) -> [IndexedTypeContext] {
    if let typeContext = enclosingTypeContext(of: syntax) {
      return [typeContext]
    }
    return []
  }

  private func resolveExtensionTargetContexts(_ extensionDecl: ExtensionDeclSyntax) -> [IndexedTypeContext] {
    let reference = makeTypeReferences(from: extensionDecl.extendedType)
    return uniqueTypeContexts(
      reference.flatMap { ref in
        resolveTypeReference(ref, lookupSite: extensionDecl)
      }
    )
  }

  private func resolveInheritedTypes(
    of typeContext: IndexedTypeContext,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    uniqueTypeContexts(
      typeContext.inheritedTypes
        .flatMap { resolveTypeReference($0, lookupSite: lookupSite) }
        .filter { $0.kind != .protocol }
    )
  }

  private func allConformanceReferences(
    for typeContext: IndexedTypeContext,
    includeExtensionConformances: Bool
  ) -> [IndexedTypeReference] {
    if includeExtensionConformances {
      return typeContext.conformances + matchingExtensions(for: typeContext).flatMap(\.conformances)
    } else {
      return typeContext.conformances
    }
  }

  private func matchingExtensions(for typeContext: IndexedTypeContext) -> [IndexedExtensionContext] {
    var exactMatches: [IndexedExtensionContext] = []
    var fallbackMatches: [IndexedExtensionContext] = []

    for extensionContext in index.extensionContexts {
      if extensionContext.targetComponents == typeContext.fullNameComponents {
        exactMatches.append(extensionContext)
      } else if extensionContext.targetComponents?.count == 1, extensionContext.targetName == typeContext.name {
        fallbackMatches.append(extensionContext)
      } else if extensionContext.targetComponents == nil, extensionContext.targetName == typeContext.name {
        fallbackMatches.append(extensionContext)
      }
    }

    if !exactMatches.isEmpty {
      return exactMatches
    }
    return fallbackMatches
  }

  private func resolveTypeReference(
    _ typeReference: IndexedTypeReference,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    if let components = typeReference.components, !components.isEmpty {
      return resolveTypeComponents(components, lookupSite: typeReference.typeSyntax)
    }

    return resolveTypeComponents([typeReference.name], lookupSite: lookupSite)
  }

  private func resolveTypeComponents(
    _ components: [String],
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    guard let first = components.first else {
      return []
    }

    if components.count == 1 {
      return resolveSimpleTypeName(first, lookupSite: lookupSite)
    }

    let fullName = components.joined(separator: ".")
    if let ids = index.typeIDsByFullName[fullName] {
      return ids.compactMap { index.typeContextsByID[$0] }
    }

    var current = resolveSimpleTypeName(first, lookupSite: lookupSite)
    for component in components.dropFirst() {
      var next: [IndexedTypeContext] = []
      for typeContext in current {
        var memberSymbols = typeContext.members.filter {
          $0.name == component && memberKindMatches($0.memberKind, requested: .type)
        }
        for extensionContext in matchingExtensions(for: typeContext) {
          memberSymbols += extensionContext.members.filter {
            $0.name == component && memberKindMatches($0.memberKind, requested: .type)
          }
        }
        for symbol in memberSymbols {
          next += typeContexts(from: symbol, lookupSite: lookupSite)
        }
      }
      current = uniqueTypeContexts(next)
      if current.isEmpty {
        break
      }
    }
    return current
  }

  private func resolveSimpleTypeName(
    _ name: String,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    var contexts: [IndexedTypeContext] = []

    if let matchingToken = lookupSite.tokens(viewMode: .sourceAccurate).first(where: {
      Identifier($0)?.name == name
    }), let identifier = Identifier(matchingToken) {
      let results = matchingToken.lookup(identifier, with: lexicalLookupConfig)
      for result in results {
        for lookupName in result.names {
          contexts += typeContexts(from: lookupName, lookupSite: matchingToken)
        }
      }
    }

    if contexts.isEmpty, let ids = index.typeIDsBySimpleName[name] {
      contexts += ids.compactMap { index.typeContextsByID[$0] }
    }

    return uniqueTypeContexts(contexts)
  }

  private func typeContexts(
    from lookupName: LookupName,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    switch lookupName {
    case .declaration(let syntax):
      guard let declaration = syntax.as(DeclSyntax.self) else {
        return []
      }
      return typeContexts(from: declaration)
    case .identifier(let syntax, _):
      return typeContexts(fromIdentifierSyntax: syntax)
    case .implicit(let implicitDecl):
      switch implicitDecl {
      case .self(let declaration), .Self(let declaration):
        return enclosingTypeContexts(of: declaration)
      case .error, .newValue, .oldValue:
        return []
      }
    case .equivalentNames(let names):
      return uniqueTypeContexts(
        names.flatMap { typeContexts(from: $0, lookupSite: lookupSite) }
      )
    }
  }

  private func typeContexts(
    from declaration: DeclSyntax
  ) -> [IndexedTypeContext] {
    if let typeContext = index.typeContextsByID[declaration.id] {
      return [typeContext]
    }

    if let typeAliasDecl = declaration.as(TypeAliasDeclSyntax.self) {
      return resolveTypeSyntax(typeAliasDecl.initializer.value, lookupSite: typeAliasDecl)
    }

    if let associatedTypeDecl = declaration.as(AssociatedTypeDeclSyntax.self) {
      return resolveAssociatedTypeDeclaration(associatedTypeDecl)
    }

    if let extensionDecl = declaration.as(ExtensionDeclSyntax.self) {
      return resolveExtensionTargetContexts(extensionDecl)
    }

    if let variableDecl = declaration.as(VariableDeclSyntax.self) {
      for binding in variableDecl.bindings {
        if let typeAnnotation = binding.typeAnnotation {
          return resolveTypeSyntax(typeAnnotation.type, lookupSite: binding)
        }
        if let initializer = binding.initializer {
          return inferTypeContexts(from: initializer.value)
        }
      }
    }

    return []
  }

  private func typeContexts(
    fromIdentifierSyntax syntax: Syntax
  ) -> [IndexedTypeContext] {
    if let genericParameter = syntax.as(GenericParameterSyntax.self) {
      return resolveGenericParameter(genericParameter)
    }

    if let functionParameter = syntax.as(FunctionParameterSyntax.self) {
      return resolveTypeSyntax(functionParameter.type, lookupSite: functionParameter)
    }

    if let closureParameter = syntax.as(ClosureParameterSyntax.self),
      let type = closureParameter.type
    {
      return resolveTypeSyntax(type, lookupSite: closureParameter)
    }

    if let accessorParameter = syntax.as(AccessorParametersSyntax.self) {
      return resolveTypeSyntax(accessorParameter.type, lookupSite: accessorParameter)
    }

    if let identifierPattern = syntax.as(IdentifierPatternSyntax.self),
      let binding = identifierPattern.parent?.as(PatternBindingSyntax.self)
    {
      if let typeAnnotation = binding.typeAnnotation {
        return resolveTypeSyntax(typeAnnotation.type, lookupSite: typeAnnotation)
      }
      if let initializer = binding.initializer {
        return inferTypeContexts(from: initializer.value)
      }
    }

    return []
  }

  private func typeContexts(
    from symbol: QualifiedLookupSymbol
  ) -> [IndexedTypeContext] {
    guard let declaration = symbol.declaration else {
      return []
    }
    return typeContexts(from: declaration)
  }

  private func resolveTypeSyntax(
    _ typeSyntax: TypeSyntax,
    lookupSite: some SyntaxProtocol
  ) -> [IndexedTypeContext] {
    if let compositionType = typeSyntax.as(CompositionTypeSyntax.self) {
      return uniqueTypeContexts(
        compositionType.elements.flatMap { element in
          resolveTypeSyntax(element.type, lookupSite: element)
        }
      )
    }

    guard let components = extractTypeComponents(from: typeSyntax) else {
      return []
    }
    return resolveTypeComponents(components, lookupSite: lookupSite)
  }

  private func resolveAssociatedTypeDeclaration(
    _ associatedTypeDecl: AssociatedTypeDeclSyntax
  ) -> [IndexedTypeContext] {
    var contexts: [IndexedTypeContext] = []

    if let inheritanceClause = associatedTypeDecl.inheritanceClause {
      contexts += inheritanceClause.inheritedTypes.flatMap { inheritedType in
        makeTypeReferences(from: inheritedType.type).flatMap { reference in
          resolveTypeReference(reference, lookupSite: inheritedType)
        }
      }
    }

    if let initializer = associatedTypeDecl.initializer {
      contexts += resolveTypeSyntax(initializer.value, lookupSite: initializer)
    }

    return uniqueTypeContexts(contexts)
  }

  private func resolveGenericParameter(
    _ genericParameter: GenericParameterSyntax
  ) -> [IndexedTypeContext] {
    guard let inheritedType = genericParameter.inheritedType else {
      return []
    }
    return resolveTypeSyntax(inheritedType, lookupSite: genericParameter)
  }

  private func publicTypeContext(
    _ indexedTypeContext: IndexedTypeContext,
    lookupSite: some SyntaxProtocol,
    cache: inout [SyntaxIdentifier: TypeContext]
  ) -> TypeContext {
    if let existing = cache[indexedTypeContext.declaration.id] {
      return existing
    }

    let extensionContexts = matchingExtensions(for: indexedTypeContext).map { extensionContext in
      ExtensionContext(
        extensionDecl: extensionContext.extensionDecl,
        members: extensionContext.members
      )
    }

    let inheritedReferences = indexedTypeContext.inheritedTypes.map { reference in
      TypeReference(
        name: reference.name,
        typeSyntax: reference.typeSyntax,
        resolvedSymbols: resolveTypeReference(reference, lookupSite: lookupSite).compactMap { context in
          symbols(from: context.declaration, defaultMemberKind: .type).first
        }
      )
    }

    let conformanceReferences = allConformanceReferences(
      for: indexedTypeContext,
      includeExtensionConformances: true
    ).map { reference in
      TypeReference(
        name: reference.name,
        typeSyntax: reference.typeSyntax,
        resolvedSymbols: resolveTypeReference(reference, lookupSite: lookupSite).compactMap { context in
          symbols(from: context.declaration, defaultMemberKind: .type).first
        }
      )
    }

    let publicContext = TypeContext(
      name: indexedTypeContext.name,
      fullName: indexedTypeContext.fullNameComponents,
      kind: indexedTypeContext.kind,
      declaration: indexedTypeContext.declaration,
      members: indexedTypeContext.members,
      inheritedTypes: inheritedReferences,
      conformances: conformanceReferences,
      extensions: extensionContexts
    )

    cache[indexedTypeContext.declaration.id] = publicContext
    return publicContext
  }

  private func uniqueTypeContexts(_ contexts: [IndexedTypeContext]) -> [IndexedTypeContext] {
    var seen: Set<SyntaxIdentifier> = []
    return contexts.filter { context in
      seen.insert(context.declaration.id).inserted
    }
  }

  private func uniqueBases(_ bases: [IndexedBase]) -> [IndexedBase] {
    var seen: Set<BaseIdentity> = []
    return bases.filter { base in
      let identity = BaseIdentity(
        kind: base.kind,
        symbolID: base.symbol?.syntax.id,
        name: base.name,
        typeIDs: base.typeContexts.map(\.declaration.id)
      )
      return seen.insert(identity).inserted
    }
  }
}

private struct BaseIdentity: Hashable {
  let kind: QualifiedLookupBaseKind
  let symbolID: SyntaxIdentifier?
  let name: String
  let typeIDs: [SyntaxIdentifier]
}

private struct CandidateIdentity: Hashable {
  let symbolID: SyntaxIdentifier
  let symbolName: String
  let baseID: SyntaxIdentifier
}

private struct IndexedBase {
  let name: String
  let kind: QualifiedLookupBaseKind
  let symbol: QualifiedLookupSymbol?
  let typeContexts: [IndexedTypeContext]
}

private struct IndexedCandidate {
  let symbol: QualifiedLookupSymbol
  let origin: QualifiedLookupCandidateOrigin
  let declaringType: IndexedTypeContext
  let baseType: IndexedTypeContext
}

private struct IndexedTypeReference {
  let name: String
  let typeSyntax: TypeSyntax
  let components: [String]?
}

private struct IndexedExtensionContext {
  let extensionDecl: ExtensionDeclSyntax
  let targetName: String
  let targetComponents: [String]?
  let members: [QualifiedLookupSymbol]
  let conformances: [IndexedTypeReference]
}

private struct IndexedTypeContext {
  let name: String
  let fullNameComponents: [String]
  let kind: TypeKind
  let declaration: DeclSyntax
  let members: [QualifiedLookupSymbol]
  let inheritedTypes: [IndexedTypeReference]
  let conformances: [IndexedTypeReference]
}

private struct QualifiedLookupIndex {
  let sourceFile: SourceFileSyntax
  let typeContextsByID: [SyntaxIdentifier: IndexedTypeContext]
  let typeIDsBySimpleName: [String: [SyntaxIdentifier]]
  let typeIDsByFullName: [String: [SyntaxIdentifier]]
  let extensionContexts: [IndexedExtensionContext]
  let importedModules: Set<String>

  init(sourceFile: SourceFileSyntax) {
    var typeContextsByID: [SyntaxIdentifier: IndexedTypeContext] = [:]
    var typeIDsBySimpleName: [String: [SyntaxIdentifier]] = [:]
    var typeIDsByFullName: [String: [SyntaxIdentifier]] = [:]
    var extensionContexts: [IndexedExtensionContext] = []
    var importedModules: Set<String> = []

    var stack: [Syntax] = [Syntax(sourceFile)]
    while let node = stack.popLast() {
      if let importDecl = node.as(ImportDeclSyntax.self),
        let topLevelImport = importDecl.path.first
      {
        importedModules.insert(canonicalIdentifierName(topLevelImport.name))
      }

      if let typeContext = makeIndexedTypeContext(from: node) {
        typeContextsByID[typeContext.declaration.id] = typeContext
        typeIDsBySimpleName[typeContext.name, default: []].append(typeContext.declaration.id)
        typeIDsByFullName[typeContext.fullNameComponents.joined(separator: "."), default: []].append(
          typeContext.declaration.id
        )
      }

      if let extensionContext = makeIndexedExtensionContext(from: node) {
        extensionContexts.append(extensionContext)
      }

      for child in node.children(viewMode: .sourceAccurate).reversed() {
        stack.append(child)
      }
    }

    self.sourceFile = sourceFile
    self.typeContextsByID = typeContextsByID
    self.typeIDsBySimpleName = typeIDsBySimpleName
    self.typeIDsByFullName = typeIDsByFullName
    self.extensionContexts = extensionContexts
    self.importedModules = importedModules
  }

  private func makeIndexedTypeContext(from node: Syntax) -> IndexedTypeContext? {
    if let actorDecl = node.as(ActorDeclSyntax.self) {
      return makeIndexedTypeContext(
        declaration: DeclSyntax(actorDecl),
        nameToken: actorDecl.name,
        kind: .actor,
        memberBlock: actorDecl.memberBlock,
        inheritanceClause: actorDecl.inheritanceClause
      )
    }

    if let classDecl = node.as(ClassDeclSyntax.self) {
      return makeIndexedTypeContext(
        declaration: DeclSyntax(classDecl),
        nameToken: classDecl.name,
        kind: .class,
        memberBlock: classDecl.memberBlock,
        inheritanceClause: classDecl.inheritanceClause
      )
    }

    if let enumDecl = node.as(EnumDeclSyntax.self) {
      return makeIndexedTypeContext(
        declaration: DeclSyntax(enumDecl),
        nameToken: enumDecl.name,
        kind: .enum,
        memberBlock: enumDecl.memberBlock,
        inheritanceClause: enumDecl.inheritanceClause
      )
    }

    if let protocolDecl = node.as(ProtocolDeclSyntax.self) {
      return makeIndexedTypeContext(
        declaration: DeclSyntax(protocolDecl),
        nameToken: protocolDecl.name,
        kind: .protocol,
        memberBlock: protocolDecl.memberBlock,
        inheritanceClause: protocolDecl.inheritanceClause
      )
    }

    if let structDecl = node.as(StructDeclSyntax.self) {
      return makeIndexedTypeContext(
        declaration: DeclSyntax(structDecl),
        nameToken: structDecl.name,
        kind: .struct,
        memberBlock: structDecl.memberBlock,
        inheritanceClause: structDecl.inheritanceClause
      )
    }

    return nil
  }

  private func makeIndexedTypeContext(
    declaration: DeclSyntax,
    nameToken: TokenSyntax,
    kind: TypeKind,
    memberBlock: MemberBlockSyntax,
    inheritanceClause: InheritanceClauseSyntax?
  ) -> IndexedTypeContext {
    let name = canonicalIdentifierName(nameToken)
    let fullName = enclosingTypePath(of: declaration) + [name]
    let inheritedReferences = inheritanceClause?.inheritedTypes.flatMap { inherited in
      makeTypeReferences(from: inherited.type)
    } ?? []

    let inheritedTypes: [IndexedTypeReference]
    let conformances: [IndexedTypeReference]

    switch kind {
    case .class:
      inheritedTypes = Array(inheritedReferences.prefix(1))
      conformances = Array(inheritedReferences.dropFirst())
    case .protocol:
      inheritedTypes = inheritedReferences
      conformances = inheritedReferences
    case .actor, .enum, .struct, .unknown:
      inheritedTypes = []
      conformances = inheritedReferences
    }

    return IndexedTypeContext(
      name: name,
      fullNameComponents: fullName,
      kind: kind,
      declaration: declaration,
      members: memberSymbols(from: memberBlock.members),
      inheritedTypes: inheritedTypes,
      conformances: conformances
    )
  }

  private func makeIndexedExtensionContext(from node: Syntax) -> IndexedExtensionContext? {
    guard let extensionDecl = node.as(ExtensionDeclSyntax.self) else {
      return nil
    }

    let targetComponents = extractTypeComponents(from: extensionDecl.extendedType)
    let targetName = targetComponents?.last ?? extensionDecl.extendedType.trimmedDescription
    let conformances = extensionDecl.inheritanceClause?.inheritedTypes.flatMap { inherited in
      makeTypeReferences(from: inherited.type)
    } ?? []

    return IndexedExtensionContext(
      extensionDecl: extensionDecl,
      targetName: targetName,
      targetComponents: targetComponents,
      members: memberSymbols(from: extensionDecl.memberBlock.members),
      conformances: conformances
    )
  }
}

private func memberSymbols(from memberList: MemberBlockItemListSyntax) -> [QualifiedLookupSymbol] {
  memberList.flatMap { memberItem in
    symbols(from: memberItem.decl, defaultMemberKind: .instance)
  }
}

private func symbols(
  from declaration: DeclSyntax,
  defaultMemberKind: QualifiedLookupMemberKind
) -> [QualifiedLookupSymbol] {
  let declarationAccessLevel = accessLevel(of: declaration)
  let declarationIsMutating = hasModifier(.mutating, in: declarationModifiers(of: declaration))

  switch declaration.as(SyntaxEnum.self) {
  case .actorDecl(let actorDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(actorDecl.name),
        kind: .actor,
        declaration: declaration,
        syntax: actorDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: actorDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .associatedTypeDecl(let associatedTypeDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(associatedTypeDecl.name),
        kind: .associatedType,
        declaration: declaration,
        syntax: associatedTypeDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: associatedTypeDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .classDecl(let classDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(classDecl.name),
        kind: .class,
        declaration: declaration,
        syntax: classDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: classDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .deinitializerDecl(let deinitializerDecl):
    return [
      QualifiedLookupSymbol(
        name: "deinit",
        kind: .deinitializer,
        declaration: declaration,
        syntax: deinitializerDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .instance,
        isMutating: declarationIsMutating,
        position: deinitializerDecl.deinitKeyword.positionAfterSkippingLeadingTrivia
      )
    ]
  case .enumDecl(let enumDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(enumDecl.name),
        kind: .enum,
        declaration: declaration,
        syntax: enumDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: enumDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .enumCaseDecl(let enumCaseDecl):
    return enumCaseDecl.elements.map { element in
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(element.name),
        kind: .enumCase,
        declaration: declaration,
        syntax: element,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: element.name.positionAfterSkippingLeadingTrivia
      )
    }
  case .functionDecl(let functionDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(functionDecl.name),
        kind: .function,
        declaration: declaration,
        syntax: functionDecl,
        accessLevel: declarationAccessLevel,
        memberKind: hasModifier(.static, in: functionDecl.modifiers) || hasModifier(.class, in: functionDecl.modifiers)
          ? .type : defaultMemberKind,
        isMutating: declarationIsMutating,
        position: functionDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .ifConfigDecl(let ifConfigDecl):
    return ifConfigDecl.clauses.flatMap { clause in
      guard let elements = clause.elements else {
        return []
      }
      if let members = elements.as(MemberBlockItemListSyntax.self) {
        return memberSymbols(from: members)
      }
      if let codeItems = elements.as(CodeBlockItemListSyntax.self) {
        return codeItems.compactMap { codeItem in
          codeItem.item.as(DeclSyntax.self)
        }.flatMap { nestedDecl in
          symbols(from: nestedDecl, defaultMemberKind: defaultMemberKind)
        }
      }
      return []
    }
  case .initializerDecl(let initializerDecl):
    return [
      QualifiedLookupSymbol(
        name: "init",
        kind: .initializer,
        declaration: declaration,
        syntax: initializerDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: initializerDecl.initKeyword.positionAfterSkippingLeadingTrivia
      )
    ]
  case .macroDecl(let macroDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(macroDecl.name),
        kind: .macro,
        declaration: declaration,
        syntax: macroDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: macroDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .protocolDecl(let protocolDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(protocolDecl.name),
        kind: .protocol,
        declaration: declaration,
        syntax: protocolDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: protocolDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .structDecl(let structDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(structDecl.name),
        kind: .struct,
        declaration: declaration,
        syntax: structDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: structDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .subscriptDecl(let subscriptDecl):
    return [
      QualifiedLookupSymbol(
        name: "subscript",
        kind: .subscriptDecl,
        declaration: declaration,
        syntax: subscriptDecl,
        accessLevel: declarationAccessLevel,
        memberKind: hasModifier(.static, in: subscriptDecl.modifiers) || hasModifier(.class, in: subscriptDecl.modifiers)
          ? .type : defaultMemberKind,
        isMutating: declarationIsMutating,
        position: subscriptDecl.subscriptKeyword.positionAfterSkippingLeadingTrivia
      )
    ]
  case .typeAliasDecl(let typeAliasDecl):
    return [
      QualifiedLookupSymbol(
        name: canonicalIdentifierName(typeAliasDecl.name),
        kind: .typeAlias,
        declaration: declaration,
        syntax: typeAliasDecl,
        accessLevel: declarationAccessLevel,
        memberKind: .type,
        isMutating: declarationIsMutating,
        position: typeAliasDecl.name.positionAfterSkippingLeadingTrivia
      )
    ]
  case .variableDecl(let variableDecl):
    let variableMemberKind: QualifiedLookupMemberKind =
      hasModifier(.static, in: variableDecl.modifiers) || hasModifier(.class, in: variableDecl.modifiers)
      ? .type : defaultMemberKind

    return variableDecl.bindings.flatMap { binding in
      collectIdentifierTokens(from: binding.pattern).map { token in
        QualifiedLookupSymbol(
          name: canonicalIdentifierName(token),
          kind: .variable,
          declaration: declaration,
          syntax: binding,
          accessLevel: declarationAccessLevel,
          memberKind: variableMemberKind,
          isMutating: declarationIsMutating,
          position: token.positionAfterSkippingLeadingTrivia
        )
      }
    }
  default:
    return []
  }
}

private func symbol(
  fromIdentifierPattern identifierPattern: IdentifierPatternSyntax,
  variableDecl: VariableDeclSyntax?
) -> QualifiedLookupSymbol {
  let declaration = variableDecl.map(DeclSyntax.init)
  return QualifiedLookupSymbol(
    name: canonicalIdentifierName(identifierPattern.identifier),
    kind: .variable,
    declaration: declaration,
    syntax: identifierPattern,
    accessLevel: accessLevel(of: declaration),
    memberKind: .none,
    isMutating: false,
    position: identifierPattern.identifier.positionAfterSkippingLeadingTrivia
  )
}

private func symbol(fromFunctionParameter parameter: FunctionParameterSyntax) -> QualifiedLookupSymbol {
  let declaration = parameter.ancestorOrSelf(mapping: { $0.as(DeclSyntax.self) })
  let name = canonicalIdentifierName(parameter.secondName ?? parameter.firstName)
  return QualifiedLookupSymbol(
    name: name,
    kind: .parameter,
    declaration: declaration,
    syntax: parameter,
    accessLevel: accessLevel(of: declaration),
    memberKind: .none,
    isMutating: false,
    position: (parameter.secondName ?? parameter.firstName).positionAfterSkippingLeadingTrivia
  )
}

private func symbol(fromClosureParameter parameter: ClosureParameterSyntax) -> QualifiedLookupSymbol {
  let declaration = parameter.ancestorOrSelf(mapping: { $0.as(DeclSyntax.self) })
  let token = parameter.secondName ?? parameter.firstName
  return QualifiedLookupSymbol(
    name: canonicalIdentifierName(token),
    kind: .parameter,
    declaration: declaration,
    syntax: parameter,
    accessLevel: accessLevel(of: declaration),
    memberKind: .none,
    isMutating: false,
    position: token.positionAfterSkippingLeadingTrivia
  )
}

private func symbol(fromAccessorParameter parameter: AccessorParametersSyntax) -> QualifiedLookupSymbol {
  let declaration = parameter.ancestorOrSelf(mapping: { $0.as(DeclSyntax.self) })
  return QualifiedLookupSymbol(
    name: canonicalIdentifierName(parameter.name),
    kind: .parameter,
    declaration: declaration,
    syntax: parameter,
    accessLevel: accessLevel(of: declaration),
    memberKind: .none,
    isMutating: false,
    position: parameter.name.positionAfterSkippingLeadingTrivia
  )
}

private func symbol(fromGenericParameter genericParameter: GenericParameterSyntax) -> QualifiedLookupSymbol {
  let declaration = genericParameter.ancestorOrSelf(mapping: { $0.as(DeclSyntax.self) })
  return QualifiedLookupSymbol(
    name: canonicalIdentifierName(genericParameter.name),
    kind: .genericParameter,
    declaration: declaration,
    syntax: genericParameter,
    accessLevel: accessLevel(of: declaration),
    memberKind: .none,
    isMutating: false,
    position: genericParameter.name.positionAfterSkippingLeadingTrivia
  )
}

private func collectIdentifierTokens(from pattern: PatternSyntax) -> [TokenSyntax] {
  if let identifierPattern = pattern.as(IdentifierPatternSyntax.self) {
    if case .wildcard = identifierPattern.identifier.tokenKind {
      return []
    }
    return [identifierPattern.identifier]
  }

  var tokens: [TokenSyntax] = []
  for child in pattern.children(viewMode: .sourceAccurate) {
    if let childPattern = child.as(PatternSyntax.self) {
      tokens += collectIdentifierTokens(from: childPattern)
    }
  }
  return tokens
}

private func makeTypeReferences(from typeSyntax: TypeSyntax) -> [IndexedTypeReference] {
  if let compositionType = typeSyntax.as(CompositionTypeSyntax.self) {
    return compositionType.elements.map { element in
      let components = extractTypeComponents(from: element.type)
      return IndexedTypeReference(
        name: components?.last ?? element.type.trimmedDescription,
        typeSyntax: element.type,
        components: components
      )
    }
  }

  let components = extractTypeComponents(from: typeSyntax)
  return [
    IndexedTypeReference(
      name: components?.last ?? typeSyntax.trimmedDescription,
      typeSyntax: typeSyntax,
      components: components
    )
  ]
}

private func extractTypeComponents(from typeSyntax: TypeSyntax) -> [String]? {
  if let identifierType = typeSyntax.as(IdentifierTypeSyntax.self) {
    return [canonicalIdentifierName(identifierType.name)]
  }

  if let memberType = typeSyntax.as(MemberTypeSyntax.self),
    let base = extractTypeComponents(from: memberType.baseType)
  {
    return base + [canonicalIdentifierName(memberType.name)]
  }

  if let optionalType = typeSyntax.as(OptionalTypeSyntax.self) {
    return extractTypeComponents(from: optionalType.wrappedType)
  }

  if let implicitlyUnwrappedOptionalType = typeSyntax.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return extractTypeComponents(from: implicitlyUnwrappedOptionalType.wrappedType)
  }

  if let metatypeType = typeSyntax.as(MetatypeTypeSyntax.self) {
    return extractTypeComponents(from: metatypeType.baseType)
  }

  if let someOrAnyType = typeSyntax.as(SomeOrAnyTypeSyntax.self) {
    return extractTypeComponents(from: someOrAnyType.constraint)
  }

  if let attributedType = typeSyntax.as(AttributedTypeSyntax.self) {
    return extractTypeComponents(from: attributedType.baseType)
  }

  return nil
}

private func enclosingTypePath(of declaration: DeclSyntax) -> [String] {
  var components: [String] = []
  var current = declaration.parent

  while let syntax = current {
    switch syntax.as(SyntaxEnum.self) {
    case .actorDecl(let actorDecl):
      components.insert(canonicalIdentifierName(actorDecl.name), at: 0)
    case .classDecl(let classDecl):
      components.insert(canonicalIdentifierName(classDecl.name), at: 0)
    case .enumDecl(let enumDecl):
      components.insert(canonicalIdentifierName(enumDecl.name), at: 0)
    case .protocolDecl(let protocolDecl):
      components.insert(canonicalIdentifierName(protocolDecl.name), at: 0)
    case .structDecl(let structDecl):
      components.insert(canonicalIdentifierName(structDecl.name), at: 0)
    case .extensionDecl(let extensionDecl):
      if let extensionComponents = extractTypeComponents(from: extensionDecl.extendedType) {
        components = extensionComponents + components
      }
    default:
      break
    }

    current = syntax.parent
  }

  return components
}
