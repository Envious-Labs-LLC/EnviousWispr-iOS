// swift-tools-version: 6.2

import PackageDescription

// The models the app downloads. Only the app links this: the keyboard never downloads anything.
let package = Package(
  name: "EnviousWisprModels",
  platforms: [
    .iOS(.v26),
    .macOS(.v26),
  ],
  products: [
    .library(
      name: "EnviousWisprModels",
      targets: ["EnviousWisprModels"]
    )
  ],
  targets: [
    .target(
      name: "EnviousWisprModels"
    ),
    .testTarget(
      name: "EnviousWisprModelsTests",
      dependencies: ["EnviousWisprModels"]
    ),
  ]
)
