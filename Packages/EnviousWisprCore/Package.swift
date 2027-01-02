// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "EnviousWisprCore",
  defaultLocalization: "en",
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
  dependencies: [
    .package(url: "https://github.com/PhoneNumberKit/PhoneNumberKit.git", exact: "5.0.11")
  ],
  targets: [
    .target(
      name: "EnviousWisprCore",
      dependencies: [
        .product(name: "PhoneNumberKit", package: "PhoneNumberKit")
      ],
      resources: [.process("Resources")]
    ),
    .testTarget(
      name: "EnviousWisprCoreTests",
      dependencies: ["EnviousWisprCore"]
    ),
  ]
)
