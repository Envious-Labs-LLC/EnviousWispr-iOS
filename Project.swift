import ProjectDescription

let appID = "com.enviouswispr.ios"
let appGroup = "group.com.enviouswispr.ios"
let microphoneUse: Plist.Value =
  "EnviousWispr turns what you say into text on this iPhone. Your audio is never sent anywhere."

/// `TUIST_TESTER=1` makes the build for our testers, which sends us what they dictate. An App Store
/// build has none of that code. `TUIST_TESTER_URL` and `TUIST_TESTER_KEY` say where to, and
/// `TUIST_TESTER_CRASHES_URL` where the app's crashes go.
let isTester = Environment.tester.getBoolean(default: false)
let testerSources: [SourceFileGlob] = isTester ? ["Tester/*.swift"] : []
let testerAppSources: [SourceFileGlob] = isTester ? ["Tester/App/*.swift"] : []
let testerPlist: [String: Plist.Value] =
  isTester
  ? [
    "TesterReportsURL": .string(Environment.testerUrl.getString(default: "")),
    "TesterKey": .string(Environment.testerKey.getString(default: "")),
  ] : [:]
let testerAppPlist: [String: Plist.Value] =
  isTester
  ? ["TesterCrashesURL": .string(Environment.testerCrashesUrl.getString(default: ""))] : [:]
let testerPackages: [Package] =
  isTester
  ? [.local(path: "Tester/EnviousWisprTester"), .local(path: "Tester/EnviousWisprCrashes")] : []
let testerProducts: [TargetDependency] =
  isTester ? [.package(product: "EnviousWisprTester")] : []
let testerAppProducts: [TargetDependency] =
  isTester ? [.package(product: "EnviousWisprCrashes")] : []
let testerSettings: SettingsDictionary =
  isTester ? ["SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) TESTER"] : [:]

/// A tester build tells iOS in its privacy manifest what it collects. The others collect nothing.
func resources(_ target: String, and more: [ResourceFileElement] = []) -> ResourceFileElements {
  let all: Path = "\(target)/Resources/**"
  guard isTester else { return .resources([.glob(pattern: all)] + more) }
  let manifest: ResourceFileElement = "Tester/\(target)/PrivacyInfo.xcprivacy"
  return .resources(
    [.glob(pattern: all, excluding: ["\(target)/Resources/PrivacyInfo.xcprivacy"]), manifest]
      + more)
}

let settings: SettingsDictionary = [
  "MARKETING_VERSION": "0.1.0",
  "CURRENT_PROJECT_VERSION": "1",
  "SWIFT_VERSION": "6.0",
  "SWIFT_STRICT_CONCURRENCY": "complete",
  "SWIFT_TREAT_WARNINGS_AS_ERRORS": "YES",
  "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
  "TARGETED_DEVICE_FAMILY": "1",
  // Signs locally, with no Apple account, so App Group access works in the Simulator.
  "CODE_SIGN_IDENTITY[sdk=iphonesimulator*]": "-",
]

let versions: [String: Plist.Value] = [
  "CFBundleShortVersionString": "$(MARKETING_VERSION)",
  "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
  "NSMicrophoneUsageDescription": microphoneUse,
].merging(testerPlist) { _, new in new }

let project = Project(
  name: "EnviousWispr",
  organizationName: "Envious Labs LLC",
  options: .options(automaticSchemesOptions: .disabled, disableSynthesizedResourceAccessors: true),
  packages: [
    .local(path: "Packages/EnviousWisprCore"),
    .local(path: "Packages/EnviousWisprDictation"),
    // Run scripts/build-mnn.sh first: it builds the engine this package links.
    .local(path: "Packages/EnviousWisprEG1"),
    .local(path: "Packages/EnviousWisprKeyboardKit"),
    .local(path: "Packages/EnviousWisprModels"),
  ] + testerPackages,
  settings: .settings(base: settings),
  targets: [
    .target(
      name: "EnviousWispr",
      destinations: [.iPhone],
      product: .app,
      bundleId: appID,
      deploymentTargets: .iOS("26.0"),
      infoPlist: .extendingDefault(
        with: versions.merging([
          "CFBundleDisplayName": "EnviousWispr",
          "UILaunchScreen": ["UIColorName": "Background"],
          "UISupportedInterfaceOrientations": [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
          ],
          "ITSAppUsesNonExemptEncryption": false,
          "NSAppTransportSecurity": ["NSAllowsLocalNetworking": true],
          "NSLocalNetworkUsageDescription":
            "EnviousWispr connects to self-hosted AI polish servers you choose on your local network.",
          "UIAppFonts": ["PlusJakartaSans-Bold.ttf"],
          "NSSupportsLiveActivities": true,
          // A dictation started outside the app goes on while another app is on screen.
          "UIBackgroundModes": ["audio"],
          "LSSupportsOpeningDocumentsInPlace": false,
          "CFBundleDocumentTypes": [
            [
              "CFBundleTypeName": "Audio",
              "CFBundleTypeRole": "Viewer",
              "LSHandlerRank": "Alternate",
              "LSItemContentTypes": [
                "public.audio",
                "public.mpeg-4-audio",
                "public.mp3",
                "com.microsoft.waveform-audio",
                "public.aiff-audio",
                "com.apple.coreaudio-format",
                "org.xiph.flac",
                "public.aac-audio",
              ],
            ],
            [
              "CFBundleTypeName": "Video",
              "CFBundleTypeRole": "Viewer",
              "LSHandlerRank": "Alternate",
              "LSItemContentTypes": [
                "public.movie",
                "public.mpeg-4",
                "com.apple.quicktime-movie",
                "com.apple.m4v-video",
              ],
            ],
          ],
        ]) { _, new in new }.merging(testerAppPlist) { _, new in new }),
      sources: .sourceFilesList(
        globs: ["App/Sources/**", "Shared/**", "Widgets/Shared/**"] + testerSources
          + testerAppSources),
      resources: resources("App", and: ["THIRD_PARTY_NOTICES.md"]),
      entitlements: .dictionary(["com.apple.security.application-groups": [.string(appGroup)]]),
      dependencies: [
        .target(name: "EnviousWisprKeyboard"),
        .target(name: "EnviousWisprWidgets"),
        .package(product: "EnviousWisprCore"),
        .package(product: "EnviousWisprDictation"),
        .package(product: "EnviousWisprEG1"),
        .package(product: "EnviousWisprModels"),
      ] + testerProducts + testerAppProducts,
      // The model's engine starts up when first used: none of it runs as the app launches. It is
      // built for Apple Silicon only, so the app has no Intel Simulator build.
      settings: .settings(
        base: [
          "OTHER_LDFLAGS": ["$(inherited)", "-Wl,-delay_framework,MNN"],
          "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
        ].merging(testerSettings) { _, new in new })
    ),
    .target(
      name: "EnviousWisprKeyboard",
      destinations: [.iPhone],
      product: .appExtension,
      bundleId: "\(appID).keyboard",
      deploymentTargets: .iOS("26.0"),
      infoPlist: .extendingDefault(
        with: versions.merging([
          "CFBundleDisplayName": "EnviousWispr",
          "NSAppTransportSecurity": ["NSAllowsLocalNetworking": true],
          "NSExtension": [
            "NSExtensionPointIdentifier": "com.apple.keyboard-service",
            "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).KeyboardViewController",
            "NSExtensionAttributes": [
              "IsASCIICapable": true,
              "PrefersRightToLeft": false,
              "PrimaryLanguage": "en-US",
              "RequestsOpenAccess": true,
            ],
          ],
        ]) { _, new in new }),
      sources: .sourceFilesList(globs: ["Keyboard/Sources/**", "Shared/**"] + testerSources),
      resources: resources("Keyboard"),
      entitlements: .dictionary(["com.apple.security.application-groups": [.string(appGroup)]]),
      dependencies: [
        .package(product: "EnviousWisprCore"),
        .package(product: "EnviousWisprDictation"),
        .package(product: "EnviousWisprEG1"),
        .package(product: "EnviousWisprKeyboardKit"),
        .package(product: "EnviousWisprModels"),
      ] + testerProducts,
      // The engine is the app's one copy, loaded only when a dictation is polished.
      settings: .settings(
        base: [
          "OTHER_LDFLAGS": ["$(inherited)", "-Wl,-delay_framework,MNN"],
          "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
        ].merging(testerSettings) { _, new in new })
    ),
    .target(
      name: "EnviousWisprWidgets",
      destinations: [.iPhone],
      product: .appExtension,
      bundleId: "\(appID).widgets",
      deploymentTargets: .iOS("26.0"),
      infoPlist: .extendingDefault(
        with: [
          "CFBundleDisplayName": "EnviousWispr",
          "CFBundleShortVersionString": "$(MARKETING_VERSION)",
          "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
          "NSExtension": ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"],
        ]),
      sources: [
        "Widgets/**", "Shared/AppGroup.swift", "Shared/Palette.swift", "Shared/LipsShape.swift",
      ],
      // The app leaves the voice note there for the widget.
      entitlements: .dictionary(["com.apple.security.application-groups": [.string(appGroup)]])
    ),
    .target(
      name: "EnviousWisprUITests",
      destinations: [.iPhone],
      product: .uiTests,
      bundleId: "\(appID).uitests",
      deploymentTargets: .iOS("26.0"),
      sources: [
        "UITests/**",
        "Shared/Palette.swift",
        "Shared/AppGroup.swift",
        "Widgets/Shared/VoiceNote.swift",
        "Widgets/Shared/VoiceNoteLockScreen.swift",
      ],
      dependencies: [.target(name: "EnviousWispr")]
    ),
    .target(
      name: "EnviousWisprAppStorePictures",
      destinations: [.iPhone],
      product: .uiTests,
      bundleId: "\(appID).storepictures",
      deploymentTargets: .iOS("26.0"),
      sources: [
        "Pictures/UITests/**",
        "UITests/AIPolishSteps.swift",
        "UITests/DictatingSteps.swift",
        "UITests/DictionarySteps.swift",
        "UITests/Reopening.swift",
        "UITests/Waiting.swift",
        "Shared/Palette.swift",
      ],
      dependencies: [.target(name: "EnviousWispr")]
    ),
  ],
  schemes: [
    .scheme(
      name: "EnviousWispr",
      buildAction: .buildAction(targets: ["EnviousWispr"]),
      testAction: .targets(["EnviousWisprUITests"]),
      runAction: .runAction(executable: "EnviousWispr")
    ),
    .scheme(
      name: "EnviousWisprAppStorePictures",
      buildAction: .buildAction(targets: ["EnviousWispr"]),
      testAction: .targets(["EnviousWisprAppStorePictures"]),
      runAction: .runAction(executable: "EnviousWispr")
    ),
  ]
)
