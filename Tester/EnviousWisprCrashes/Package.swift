// swift-tools-version: 6.2
import PackageDescription

// Crash reports of a tester build's app, through Sentry. The keyboard has none of it. The one file
// we need is named here, not Sentry's package, which would fetch ten times as much.
let package = Package(
  name: "EnviousWisprCrashes",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [.library(name: "EnviousWisprCrashes", targets: ["EnviousWisprCrashes"])],
  targets: [
    .binaryTarget(
      name: "Sentry",
      url:
        "https://github.com/getsentry/sentry-cocoa/releases/download/9.37.1/Sentry.xcframework.zip",
      checksum: "22174ed89b687008810ccdd19a9c717eb960eefe5a1796deea90dcae08d448d8"),
    .target(
      name: "EnviousWisprCrashes", dependencies: ["Sentry"],
      linkerSettings: [.linkedLibrary("c++")]),
    .testTarget(name: "EnviousWisprCrashesTests", dependencies: ["EnviousWisprCrashes", "Sentry"]),
  ]
)
