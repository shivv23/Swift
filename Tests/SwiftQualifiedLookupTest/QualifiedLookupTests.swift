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

import SwiftQualifiedLookup
import XCTest

final class QualifiedLookupTests: XCTestCase {
  func testDirectTypeMembers() {
    assertQualifiedLookup(
      source: """
        struct A {
          static func 1️⃣f() {}
          static var 2️⃣f: Int { 0 }
          func 3️⃣f() {}
        }
        func test() {
          A.4️⃣f
        }
        """,
      references: [
        "4️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .directMember),
          ExpectedQualifiedCandidate(marker: "2️⃣", origin: .directMember),
        ]
      ]
    )
  }

  func testExtensionMembers() {
    assertQualifiedLookup(
      source: """
        struct A {}
        extension A {
          static func 1️⃣f() {}
        }
        func test() {
          A.2️⃣f
        }
        """,
      references: [
        "2️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .extensionMember)
        ]
      ]
    )
  }

  func testInheritedMembers() {
    assertQualifiedLookup(
      source: """
        class Base {
          class func 1️⃣f() {}
        }
        class Child: Base {}
        func test() {
          Child.2️⃣f
        }
        """,
      references: [
        "2️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .inheritedMember)
        ]
      ]
    )
  }

  func testProtocolRequirementsAndDefaults() {
    assertQualifiedLookup(
      source: """
        protocol P {
          static func 1️⃣f()
        }
        extension P {
          static func 2️⃣f() {}
        }
        struct S: P {
          static func 3️⃣f() {}
        }
        func test() {
          S.4️⃣f
        }
        """,
      references: [
        "4️⃣": [
          ExpectedQualifiedCandidate(marker: "3️⃣", origin: .directMember),
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .protocolRequirement),
          ExpectedQualifiedCandidate(marker: "2️⃣", origin: .protocolExtensionMember),
        ]
      ]
    )
  }

  func testTypeAliasBaseResolution() {
    assertQualifiedLookup(
      source: """
        struct A {
          static func 1️⃣f() {}
        }
        typealias 2️⃣Alias = A
        func test() {
          Alias.3️⃣f
        }
        """,
      references: [
        "3️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .directMember)
        ]
      ]
    )
  }

  func testConstrainedGenericParameterInstanceLookup() {
    assertQualifiedLookup(
      source: """
        protocol P {
          func 1️⃣f()
        }
        func test<T: P>(value: T) {
          value.2️⃣f
        }
        """,
      references: [
        "2️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .protocolRequirement)
        ]
      ]
    )
  }

  func testNestedQualifiedChain() {
    assertQualifiedLookup(
      source: """
        enum Outer {
          struct 1️⃣Inner {
            static func 2️⃣f() {}
          }
        }
        func test() {
          Outer.3️⃣Inner.4️⃣f
        }
        """,
      references: [
        "4️⃣": [
          ExpectedQualifiedCandidate(marker: "2️⃣", origin: .directMember)
        ]
      ]
    )
  }

  func testPrivateMemberVisibility() {
    assertQualifiedLookup(
      source: """
        struct A {
          private static func 1️⃣f() {}
          static func g() {
            A.2️⃣f
          }
        }
        func outside() {
          A.3️⃣f
        }
        """,
      references: [
        "2️⃣": [
          ExpectedQualifiedCandidate(marker: "1️⃣", origin: .directMember)
        ],
        "3️⃣": [],
      ]
    )
  }

  func testModuleBaseIsTracked() {
    assertQualifiedLookup(
      source: """
        import Foundation
        func test() {
          Foundation.1️⃣Date
        }
        """,
      references: [
        "1️⃣": []
      ],
      expectedBaseKinds: [
        "1️⃣": [.module]
      ]
    )
  }

  func testConfigurationCanDisableInheritedLookup() {
    assertQualifiedLookup(
      source: """
        class Base {
          class func 1️⃣f() {}
        }
        class Child: Base {}
        func test() {
          Child.2️⃣f
        }
        """,
      references: [
        "2️⃣": []
      ],
      configuration: QualifiedLookupConfiguration(
        includeInheritedMembers: false,
        includeExtensionMembers: true,
        includeProtocolRequirements: true,
        includeProtocolExtensionMembers: true,
        respectAccessControl: true
      )
    )
  }
}
