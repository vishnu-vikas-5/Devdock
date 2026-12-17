// swift-tools-version:5.9
//
// Devdock's logic lives in two libraries so it can be built and unit-tested
// with `swift build` / `swift test`, without the app bundle:
//
//   DevdockCore  - ports, vault, git safety, settings (Foundation + CryptoKit)
//   DevdockProxy - the *.localhost reverse proxy (SwiftNIO)
//
// The menu bar app itself (SwiftUI, AppKit, Keychain, LocalAuthentication)
// lives in DevdockApp/ and is built by the Xcode project generated from
// project.yml. See README.md.
import PackageDescription

let package = Package(
    name: "Devdock",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "DevdockCore", targets: ["DevdockCore"]),
        .library(name: "DevdockProxy", targets: ["DevdockProxy"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
    ],
    targets: [
        .target(
            name: "DevdockCore",
            path: "Sources/DevdockCore",
            resources: [.copy("Resources/devdock-pre-commit.sh")]
        ),
        .target(
            name: "DevdockProxy",
            dependencies: [
                "DevdockCore",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
            path: "Sources/DevdockProxy"
        ),
        .testTarget(
            name: "DevdockCoreTests",
            dependencies: ["DevdockCore", "DevdockProxy"],
            path: "Tests/DevdockCoreTests"
        ),
    ]
)
