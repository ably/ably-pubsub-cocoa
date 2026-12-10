// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "ably-pubsub-cocoa",
    platforms: [
        .macOS(.v12),
        .iOS(.v15),
        .tvOS(.v15)
    ],
    products: [
        // The main SDK product.
        .library(
            name: "AblyPubSubDevice",
            targets: ["AblyPubSubDevice", "AblyPubSubDeviceSwift"]
        ),
        // The LiveObjects plugin.
        .library(
            name: "AblyLiveObjects",
            targets: ["AblyLiveObjects"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/rvi/msgpack-objective-C", from: "0.4.0"),
        .package(url: "https://github.com/ably/delta-codec-cocoa", from: "1.3.5"),
        .package(url: "https://github.com/quick/nimble", from: "11.2.2")
    ],
    targets: [
        // The main SDK target.
        .target(
            name: "AblyPubSubDevice",
            dependencies: [
                .product(name: "msgpack", package: "msgpack-objective-C"),
                .product(name: "AblyDeltaCodec", package: "delta-codec-cocoa"),
                .target(name: "_AblyPluginSupportPrivate")
            ],
            path: "Source",
            resources: [.copy("PrivacyInfo.xcprivacy")],
            publicHeadersPath: "include",
            cSettings: [
                .define("ABLY_SUPPORTS_PLUGINS"),
                .headerSearchPath("PrivateHeaders"),
                .headerSearchPath("PrivateHeaders/Ably"),
                .headerSearchPath("include/AblyPubSubDevice"),
                .headerSearchPath("SocketRocket"),
                .headerSearchPath("SocketRocket/Internal"),
                .headerSearchPath("SocketRocket/Internal/Security"),
                .headerSearchPath("SocketRocket/Internal/Proxy"),
                .headerSearchPath("SocketRocket/Internal/Utilities"),
                .headerSearchPath("SocketRocket/Internal/RunLoop"),
                .headerSearchPath("SocketRocket/Internal/Delegate"),
                .headerSearchPath("SocketRocket/Internal/IOConsumer"),
            ]
        ),
        // The Swift overlay: re-exports the main SDK target and adds `async` versions of its callback-based operations. It is a separate module because SPM doesn't allow mixed-language targets, and the Objective-C module keeps the `AblyPubSubDevice` name so that `@import AblyPubSubDevice;` keeps working from Objective-C.
        .target(
            name: "AblyPubSubDeviceSwift",
            dependencies: [
                .target(name: "AblyPubSubDevice"),
            ],
            path: "Swift/Sources/AblyPubSubDeviceSwift"
        ),
        .testTarget(
            name: "AblyPubSubDeviceSwiftTests",
            dependencies: [
                .target(name: "AblyPubSubDeviceSwift"),
                .byName(name: "AblyTesting"),
            ],
            path: "Swift/Tests/AblyPubSubDeviceSwiftTests"
        ),
        .target(
            name: "AblyLiveObjects",
            dependencies: [
                .target(name: "AblyPubSubDevice"),
                .target(name: "_AblyPluginSupportPrivate"),
            ],
            path: "LiveObjects/Sources/AblyLiveObjects"
        ),
        .testTarget(
            name: "AblyLiveObjectsTests",
            dependencies: [
                .target(name: "AblyLiveObjects"),
                .target(name: "AblyLiveObjectsTesting"),
                .target(name: "AblyPubSubDevice"),
                .target(name: "_AblyPluginSupportPrivate"),
                .byName(name: "AblyTesting"),
            ],
            path: "LiveObjects/Tests/AblyLiveObjectsTests",
            exclude: [
                "CLAUDE.md"
            ]
        ),
        // Test-support module hosting internal-access extensions of
        // AblyLiveObjects types (via @testable import), plus shared test
        // helpers/mocks, so production sources stay free of test plumbing.
        // Consumed by the LiveObjects test targets via
        // @testable import AblyLiveObjectsTesting; deliberately not a
        // product member, so it is unreachable from — and never built by —
        // consumers of the shipped AblyLiveObjects library. See
        // Test/AblyLiveObjectsTesting/README.md.
        .target(
            name: "AblyLiveObjectsTesting",
            dependencies: [
                .target(name: "AblyLiveObjects"),
                .target(name: "AblyPubSubDevice"),
                .target(name: "_AblyPluginSupportPrivate"),
            ],
            path: "Test/AblyLiveObjectsTesting",
            exclude: [
                "README.md"
            ]
        ),
        // Private API of the SDK, exposed to Ably-authored plugins.
        .target(
            name: "_AblyPluginSupportPrivate",
            path: "_AblyPluginSupportPrivate"
        ),
        .testTarget(
            name: "AblyTests",
            dependencies: [
                .byName(name: "AblyPubSubDevice"),
                .byName(name: "AblyTesting"),
                .byName(name: "AblyTestingObjC"),
                .product(name: "Nimble", package: "nimble"),
                .target(name: "_AblyPluginSupportPrivate")
            ],
            path: "Test/AblyTests",
            resources: [
                .copy("ably-common")
            ],
            swiftSettings: [
                // This test code predates the Swift 6 language mode.
                .swiftLanguageMode(.v5)
            ]
        ),
        // Universal Test Suite (UTS)
        // A standalone Swift Testing suite (import Testing / @Suite) derived from the language-neutral
        // specs in the `ably/specification` repo (uts/).
        .testTarget(
            name: "UTS",
            dependencies: [
                .byName(name: "AblyPubSubDevice"),
                .target(name: "_AblyPluginSupportPrivate"),
                // The `objects` UTS module tests the LiveObjects plugin's public API.
                .target(name: "AblyLiveObjects"),
                // Shared LiveObjects test helpers/mocks + internal-access seams,
                // used by the objects UTS ports.
                .target(name: "AblyLiveObjectsTesting"),
                // Shared provisioning-retry helper (Helpers/ProvisioningRetry.swift).
                .byName(name: "AblyTesting"),
            ],
            path: "Test/UTS",
            exclude: [
                "README.md",
                "deviations.md"
            ],
            swiftSettings: [
                // Build the UTS suite in the Swift 6 language mode (strict concurrency checking) so the
                // compiler catches data races in the harness/tests. Only affects this test target (not
                // the shipped product).
                .swiftLanguageMode(.v6)
            ]
        ),
        // A soak test: many realtime clients driven against faked HTTP, WebSocket and
        // reachability implementations for twenty minutes. It is skipped unless
        // RUN_SOAK_TEST is set in the environment, so `swift test` and CI never spend that
        // time on it. See Test/AblySoakTests/SoakTest.swift.
        .testTarget(
            name: "AblySoakTests",
            dependencies: [
                .byName(name: "AblyPubSubDevice"),
            ],
            path: "Test/AblySoakTests",
            swiftSettings: [
                // This test code predates the Swift 6 language mode.
                .swiftLanguageMode(.v5)
            ]
        ),
        // A handful of tests written in Objective-C (they can't be part of AblyTests because SPM doesn't allow mixed-language targets).
        .testTarget(
            name: "AblyTestsObjC",
            dependencies: [
                .byName(name: "AblyPubSubDevice"),
                .byName(name: "AblyTesting"),
                .byName(name: "AblyTestingObjC"),
            ],
            path: "Test/AblyTestsObjC"
        ),
        // Provides test helpers used by both AblyTests and AblyTestsObjC.
        .target(
            name: "AblyTesting",
            dependencies: [
                .byName(name: "AblyPubSubDevice"),
            ],
            path: "Test/AblyTesting",
            swiftSettings: [
                // This test code predates the Swift 6 language mode.
                .swiftLanguageMode(.v5)
            ]
        ),
        // Provides test helpers written in Objective-C (they can't be part of AblyTesting because SPM doesn't allow mixed-language targets).
        .target(
            name: "AblyTestingObjC",
            path: "Test/AblyTestingObjC",
            cSettings: [
                .headerSearchPath("Dependencies/steipete"),
            ]
        )
    ]
)

