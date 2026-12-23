// swift-tools-version: 6.2
import PackageDescription

/// The language features the app target builds with: the five `SWIFT_APPROACHABLE_CONCURRENCY` stands for, and
/// `MemberImportVisibility`. Default isolation stays nonisolated, except in `GradaData`, `GradaPresentation`, `GradaDesign`
/// and `GradaUI`: their files came from the app, where it is `MainActor`.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("DisableOutwardActorInference"),
    .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "GradaKit",
    defaultLocalization: "en",
    // The app runs on iOS; macOS is here so `swift test` can run the tests without a simulator. macOS 15 is the first
    // with the workout effort types `HealthKitReader` reads from iOS 18 on.
    platforms: [.iOS(.v17), .macOS(.v15)],
    products: [
        .library(name: "GradaDomain", targets: ["GradaDomain"]),
        .library(name: "GradaData", targets: ["GradaData"]),
        .library(name: "GradaPresentation", targets: ["GradaPresentation"]),
        .library(name: "GradaDesign", targets: ["GradaDesign"]),
        .library(name: "GradaUI", targets: ["GradaUI"]),
    ],
    targets: [
        .target(name: "GradaDomain", swiftSettings: swiftSettings),
        .target(name: "GradaData", dependencies: ["GradaDomain"],
                swiftSettings: swiftSettings + [.defaultIsolation(MainActor.self)]),
        .target(name: "GradaPresentation", dependencies: ["GradaDomain"],
                resources: [.process("Localizable.xcstrings")],
                swiftSettings: swiftSettings + [.defaultIsolation(MainActor.self)]),
        // UIKit colors and iOS views. `swift test` builds every target for the Mac, so each file in these two is inside
        // `#if os(iOS)`.
        .target(name: "GradaDesign", dependencies: ["GradaDomain"],
                swiftSettings: swiftSettings + [.defaultIsolation(MainActor.self)]),
        .target(name: "GradaUI", dependencies: ["GradaDesign", "GradaPresentation", "GradaDomain"],
                resources: [.process("Localizable.xcstrings")],
                swiftSettings: swiftSettings + [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "GradaDomainTests", dependencies: ["GradaDomain"], swiftSettings: swiftSettings),
        .testTarget(name: "GradaDataTests", dependencies: ["GradaData", "GradaDomain"], swiftSettings: swiftSettings),
        .testTarget(name: "GradaPresentationTests", dependencies: ["GradaPresentation", "GradaDomain"], swiftSettings: swiftSettings),
    ],
    swiftLanguageModes: [.v5]
)
