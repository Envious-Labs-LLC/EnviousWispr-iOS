// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "EnviousWisprKeyboardKit",
  defaultLocalization: "en",
  platforms: [.iOS("26.0")],
  products: [.library(name: "EnviousWisprKeyboardKit", targets: ["EnviousWisprKeyboardKit"])],
  targets: [
    .target(
      name: "EnviousWisprKeyboardKit",
      resources: [.process("Data")]
    ),
    .testTarget(
      name: "EnviousWisprKeyboardKitTests",
      dependencies: ["EnviousWisprKeyboardKit"],
      resources: [.copy("Fixtures")]
    ),
  ]
)
