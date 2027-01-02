// swift-tools-version: 6.2
import PackageDescription

// A tester build reports what each dictation became. No other build has that code.
let tester: [SwiftSetting] =
  Context.environment["TUIST_TESTER"] == "1" ? [.define("TESTER")] : []

let package = Package(
  name: "EnviousWisprDictation",
  defaultLocalization: "en",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [
    .library(name: "EnviousWisprDictation", targets: ["EnviousWisprDictation"])
  ],
  dependencies: [.package(path: "../EnviousWisprCore")],
  targets: [
    .target(
      name: "EnviousWisprDictation",
      dependencies: ["EnviousWisprCore"],
      resources: [.process("Resources")],
      swiftSettings: tester
    ),
    .testTarget(
      name: "EnviousWisprDictationTests",
      dependencies: ["EnviousWisprDictation", "EnviousWisprCore"], swiftSettings: tester),
  ]
)
