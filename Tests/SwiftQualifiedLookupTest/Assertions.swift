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

@_spi(Testing) import SwiftSyntax
import SwiftParser
import SwiftQualifiedLookup
import XCTest
import _SwiftSyntaxTestSupport

struct ExpectedQualifiedCandidate {
  let marker: String
  let origin: QualifiedLookupCandidateOrigin
}

func assertQualifiedLookup(
  source: String,
  references: [String: [ExpectedQualifiedCandidate]],
  expectedBaseKinds: [String: [QualifiedLookupBaseKind]] = [:],
  configuration: QualifiedLookupConfiguration = QualifiedLookupConfiguration(),
  file: StaticString = #filePath,
  line: UInt = #line
) {
  let (markers, textWithoutMarkers) = extractMarkers(source)

  var parser = Parser(textWithoutMarkers)
  let sourceFile = SourceFileSyntax.parse(from: &parser)
  let lookup = QualifiedLookup(sourceFile: sourceFile)

  for marker in references.keys.sorted() {
    guard let markerPosition = markers[marker] else {
      XCTFail("Missing marker \(marker)", file: file, line: line)
      continue
    }

    let absolutePosition = AbsolutePosition(utf8Offset: markerPosition)
    guard let tokenAtMarker = sourceFile.token(at: absolutePosition) else {
      XCTFail("Missing token at marker \(marker)", file: file, line: line)
      continue
    }
    guard let memberAccess = tokenAtMarker.ancestorOrSelf(mapping: { $0.as(MemberAccessExprSyntax.self) }) else {
      XCTFail("Missing MemberAccessExprSyntax at marker \(marker)", file: file, line: line)
      continue
    }

    let result = lookup.lookup(memberAccess: memberAccess, configuration: configuration)
    let expectedCandidates = references[marker] ?? []

    XCTAssertEqual(
      result.candidates.count,
      expectedCandidates.count,
      "Mismatch in candidate count for marker \(marker)",
      file: file,
      line: line
    )

    for (actual, expected) in zip(result.candidates, expectedCandidates) {
      guard let expectedPosition = markers[expected.marker] else {
        XCTFail("Missing expected marker \(expected.marker)", file: file, line: line)
        continue
      }

      XCTAssertEqual(
        actual.symbol.position,
        AbsolutePosition(utf8Offset: expectedPosition),
        "Unexpected symbol position for marker \(marker)",
        file: file,
        line: line
      )
      XCTAssertEqual(
        actual.origin,
        expected.origin,
        "Unexpected candidate origin for marker \(marker)",
        file: file,
        line: line
      )
    }

    if let expectedKinds = expectedBaseKinds[marker] {
      XCTAssertEqual(
        result.bases.map(\.kind),
        expectedKinds,
        "Unexpected base kinds for marker \(marker)",
        file: file,
        line: line
      )
    }
  }
}
