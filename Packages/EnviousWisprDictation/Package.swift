// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "EnviousWisprDictation",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [
    .library(name: "EnviousWisprDictation", targets: ["EnviousWisprDictation"])
  ],
  dependencies: [.package(path: "../EnviousWisprCore")],
  targets: [
    .target(name: "EnviousWisprDictation", dependencies: ["EnviousWisprCore"]),
    .testTarget(
      name: "EnviousWisprDictationTests",
      dependencies: ["EnviousWisprDictation", "EnviousWisprCore"]),
  ]
)
