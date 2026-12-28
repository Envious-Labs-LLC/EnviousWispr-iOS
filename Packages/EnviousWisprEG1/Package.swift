// swift-tools-version: 6.2

import PackageDescription

// EG-1 Micro, the on-device polish model, run by MNN. scripts/build-mnn.sh builds MNN into
// Frameworks before this package can build. Only the app links it, never the keyboard.
// As in EnviousWisprDictation.
let tester: [SwiftSetting] =
  Context.environment["TUIST_TESTER"] == "1" ? [.define("TESTER")] : []

let package = Package(
  name: "EnviousWisprEG1",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [
    .library(name: "EnviousWisprEG1", targets: ["EnviousWisprEG1"])
  ],
  dependencies: [
    .package(path: "../EnviousWisprCore"), .package(path: "../EnviousWisprDictation"),
  ],
  targets: [
    .binaryTarget(name: "MNN", path: "Frameworks/MNN.xcframework"),
    .target(name: "CEG1", dependencies: ["MNN"]),
    .target(
      name: "EnviousWisprEG1",
      dependencies: ["CEG1", "EnviousWisprCore", "EnviousWisprDictation"], swiftSettings: tester),
    .testTarget(
      name: "EnviousWisprEG1Tests",
      dependencies: ["EnviousWisprEG1", "EnviousWisprCore", "EnviousWisprDictation"],
      swiftSettings: tester),
  ],
  cxxLanguageStandard: .cxx17
)
