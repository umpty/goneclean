// swift-tools-version: 6.4

import PackageDescription

let settings: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .strictMemorySafety(),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "goneclean",
  platforms: [.macOS(.v15)],
  products: [
    .executable(
      name: "goneclean",
      targets: ["GonecleanApp"]
    )
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2")
  ],
  targets: [
    .target(
      name: "GonecleanFiles",
      swiftSettings: settings
    ),
    .target(
      name: "GonecleanCore",
      dependencies: ["GonecleanFiles"],
      swiftSettings: settings
    ),
    .target(
      name: "GonecleanInterface",
      dependencies: ["GonecleanCore", "GonecleanFiles"],
      swiftSettings: settings + [.defaultIsolation(MainActor.self)]
    ),
    .target(
      name: "GonecleanSystem",
      dependencies: ["GonecleanCore", "GonecleanFiles", "GonecleanInterface"],
      swiftSettings: settings
    ),
    .executableTarget(
      name: "GonecleanApp",
      dependencies: [
        "GonecleanCore",
        "GonecleanInterface",
        "GonecleanSystem",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "GonecleanTests",
      dependencies: ["GonecleanCore", "GonecleanFiles", "GonecleanSystem"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "GonecleanInterfaceTests",
      dependencies: [
        "GonecleanCore", "GonecleanFiles", "GonecleanInterface", "GonecleanSystem",
      ],
      swiftSettings: settings + [.defaultIsolation(MainActor.self)]
    ),
    .testTarget(
      name: "GonecleanAppTests",
      dependencies: ["GonecleanApp"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
