// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "EnviousWisprDictation",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [
    .library(name: "EnviousWisprDictation", targets: ["EnviousWisprDictation"])
  ],
  targets: [
    .target(name: "EnviousWisprDictation"),
    .testTarget(name: "EnviousWisprDictationTests", dependencies: ["EnviousWisprDictation"]),
  ]
)
