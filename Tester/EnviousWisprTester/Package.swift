// swift-tools-version: 6.2
import PackageDescription

// Keeps the reports of a tester build until our server has them. Only a tester build has this
// package, so it needs TUIST_TESTER=1 to build at all: what it sends comes with that flag.
let package = Package(
  name: "EnviousWisprTester",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [.library(name: "EnviousWisprTester", targets: ["EnviousWisprTester"])],
  dependencies: [.package(path: "../../Packages/EnviousWisprDictation")],
  targets: [
    .target(
      name: "EnviousWisprTester", dependencies: ["EnviousWisprDictation"],
      swiftSettings: [.define("TESTER")]),
    .testTarget(
      name: "EnviousWisprTesterTests",
      dependencies: ["EnviousWisprTester", "EnviousWisprDictation"],
      swiftSettings: [.define("TESTER")]),
  ]
)
