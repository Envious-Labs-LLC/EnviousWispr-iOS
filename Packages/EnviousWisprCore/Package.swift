// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "EnviousWisprCore",
  platforms: [
    .iOS(.v26),
    .macOS(.v26),
  ],
  products: [
    .library(
      name: "EnviousWisprCore",
      targets: ["EnviousWisprCore"]
    )
  ],
  targets: [
    .target(
      name: "EnviousWisprCore"
    ),
    .testTarget(
      name: "EnviousWisprCoreTests",
      dependencies: ["EnviousWisprCore"]
    ),
  ]
)
