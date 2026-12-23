// swift-tools-version: 6.0
import PackageDescription

/// The language features the app target builds with: the five `SWIFT_APPROACHABLE_CONCURRENCY` stands for, and
/// `MemberImportVisibility`. Default isolation stays nonisolated; the app's is `MainActor`.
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
    // The app runs on iOS; macOS is here so `swift test` can run the tests without a simulator.
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GradaDomain", targets: ["GradaDomain"]),
    ],
    targets: [
        .target(name: "GradaDomain", swiftSettings: swiftSettings),
        .testTarget(name: "GradaDomainTests", dependencies: ["GradaDomain"], swiftSettings: swiftSettings),
    ],
    swiftLanguageModes: [.v5]
)
