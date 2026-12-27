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
    .library(
      name: "Goneclean",
      targets: ["Goneclean"]
    ),
    .executable(
      name: "goneclean",
      targets: ["GonecleanCLI"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/apple/swift-system", from: "1.9.1"),
  ],
  targets: [
    .target(
      name: "Goneclean",
      swiftSettings: settings
    ),
    .executableTarget(
      name: "GonecleanCLI",
      dependencies: [
        "Goneclean",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "SystemPackage", package: "swift-system"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "GonecleanTests",
      dependencies: ["Goneclean"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "GonecleanCLITests",
      dependencies: ["GonecleanCLI"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
