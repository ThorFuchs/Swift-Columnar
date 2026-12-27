// swift-tools-version: 6.2
// SPDX-License-Identifier: Apache-2.0
// Uses the package the way an app does. Xcode has no option for the traits of a package it builds directly.
import Foundation
import PackageDescription

let traits = (ProcessInfo.processInfo.environment["COLUMNAR_TRAITS"] ?? "defaults").split(separator: ",").map(String.init)

let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "Consumer", type: .dynamic, targets: ["Consumer"])],
    dependencies: [
        .package(name: "Swift-Columnar", path: "../..", traits: Set(traits.map { $0 == "defaults" ? .defaults : .init(stringLiteral: $0) }))
    ],
    targets: [.target(name: "Consumer", dependencies: [.product(name: "Columnar", package: "Swift-Columnar")])]
)
