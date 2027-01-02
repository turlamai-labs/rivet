// swift-tools-version: 6.0
//
// Root manifest so downstream hosts depend on rivet as a released SwiftPM
// package (issue #238):
//
//     .package(url: "https://github.com/turlamai-labs/rivet.git",
//              from: "0.11.0")
//
// The in-repo platform packages under platform/ keep their own manifests
// for path-based consumption from `raco rivet build` environments; this
// root package exposes the same products from a tag.

import PackageDescription

let package = Package(
    name: "rivet",
    platforms: [
        .macOS(.v14),
        .iOS(.v16),
        .watchOS(.v9)
    ],
    products: [
        .library(name: "RivetRuntime", targets: ["RivetRuntime"]),
        .library(name: "RivetDevice", targets: ["RivetDevice"]),
        .library(
            name: "RivetDeviceAppleSecurity",
            targets: ["RivetDeviceAppleSecurity"]
        ),
        .library(name: "RivetDeviceSession", targets: ["RivetDeviceSession"]),
        .library(
            name: "RivetDeviceAppleTransport",
            targets: ["RivetDeviceAppleTransport"]
        ),
        .library(name: "RivetWatchConnectivity", targets: ["RivetWatchConnectivity"]),
        .library(
            name: "RivetDeviceAppleCompanion",
            targets: ["RivetDeviceAppleCompanion"]
        ),
        .library(
            name: "RivetDeviceAppleCompanionUI",
            targets: ["RivetDeviceAppleCompanionUI"]
        ),
        .library(name: "RivetEmbedding", type: .static, targets: ["RivetEmbedding"]),
        .library(name: "RivetSystem", targets: ["RivetSystem"]),
        .library(name: "RivetUpdate", targets: ["RivetUpdate"]),
        .library(name: "RivetUI", targets: ["RivetUI"])
    ],
    targets: [
        .target(
            name: "RivetRuntime",
            path: "platform/macos/Sources/RivetRuntime"
        ),
        .target(
            name: "RivetDevice",
            path: "platform/macos/Sources/RivetDevice"
        ),
        .target(
            name: "RivetDeviceAppleSecurity",
            dependencies: ["RivetDevice"],
            path: "platform/macos/Sources/RivetDeviceAppleSecurity",
            linkerSettings: [
                .linkedFramework("Security")
            ]
        ),
        .target(
            name: "RivetDeviceSession",
            dependencies: ["RivetDevice", "RivetRuntime"],
            path: "platform/macos/Sources/RivetDeviceSession",
            linkerSettings: [
                .linkedFramework("CryptoKit")
            ]
        ),
        .target(
            name: "RivetDeviceAppleTransport",
            dependencies: ["RivetDevice", "RivetDeviceSession"],
            path: "platform/macos/Sources/RivetDeviceAppleTransport",
            linkerSettings: [
                .linkedFramework("CryptoKit"),
                .linkedFramework("Network"),
                .linkedFramework("Security")
            ]
        ),
        .target(
            name: "RivetDeviceAppleCompanion",
            dependencies: [
                "RivetDevice",
                "RivetDeviceSession",
                "RivetDeviceAppleSecurity",
                "RivetDeviceAppleTransport"
            ],
            path: "platform/macos/Sources/RivetDeviceAppleCompanion",
            linkerSettings: [
                .linkedFramework("Network")
            ]
        ),
        .target(
            name: "RivetDeviceAppleCompanionUI",
            dependencies: [
                "RivetDevice",
                "RivetDeviceAppleTransport",
                "RivetDeviceAppleCompanion"
            ],
            path: "platform/macos/Sources/RivetDeviceAppleCompanionUI"
        ),
        .target(
            name: "RivetWatchConnectivity",
            dependencies: ["RivetDevice"],
            path: "platform/macos/Sources/RivetWatchConnectivity"
        ),
        .target(
            name: "CRivetRacket",
            path: "platform/macos/Sources/CRivetRacket",
            publicHeadersPath: "include"
        ),
        .target(
            name: "RivetEmbedding",
            dependencies: ["RivetRuntime", "CRivetRacket"],
            path: "platform/macos/Sources/RivetEmbedding"
        ),
        .target(
            name: "RivetSystem",
            path: "platform/macos/Sources/RivetSystem",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .target(
            name: "RivetUI",
            dependencies: ["RivetRuntime"],
            path: "platform/macos/Sources/RivetUI"
        ),
        .target(
            name: "RivetUpdate",
            path: "platform/macos/Sources/RivetUpdate",
            linkerSettings: [
                .linkedFramework("CryptoKit")
            ]
        ),
        .testTarget(
            name: "RivetRuntimeTests",
            dependencies: ["RivetRuntime"],
            path: "platform/macos/Tests/RivetRuntimeTests"
        ),
        .testTarget(
            name: "RivetDeviceTests",
            dependencies: ["RivetDevice"],
            path: "platform/macos/Tests/RivetDeviceTests"
        ),
        .testTarget(
            name: "RivetDeviceAppleSecurityTests",
            dependencies: ["RivetDevice", "RivetDeviceAppleSecurity"],
            path: "platform/macos/Tests/RivetDeviceAppleSecurityTests"
        ),
        .testTarget(
            name: "RivetDeviceSessionTests",
            dependencies: ["RivetDevice", "RivetDeviceSession"],
            path: "platform/macos/Tests/RivetDeviceSessionTests"
        ),
        .testTarget(
            name: "RivetDeviceAppleTransportTests",
            dependencies: ["RivetDeviceAppleTransport", "RivetDeviceSession"],
            path: "platform/macos/Tests/RivetDeviceAppleTransportTests"
        ),
        .testTarget(
            name: "RivetDeviceAppleCompanionTests",
            dependencies: ["RivetDeviceAppleCompanion"],
            path: "platform/macos/Tests/RivetDeviceAppleCompanionTests"
        ),
        .testTarget(
            name: "RivetSystemTests",
            dependencies: ["RivetSystem"],
            path: "platform/macos/Tests/RivetSystemTests"
        ),
        .testTarget(
            name: "RivetUpdateTests",
            dependencies: ["RivetUpdate"],
            path: "platform/macos/Tests/RivetUpdateTests"
        )
    ]
)
