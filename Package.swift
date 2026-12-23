// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Clippy",
    platforms: [.macOS(.v26)],
    dependencies: [
        // GRDB 7.12.1 built against SQLCipher, so the history can be encrypted (Vendor/README.md).
        .package(path: "Vendor/GRDB.swift"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.10.1"),
        .package(url: "https://github.com/LebJe/TOMLKit.git", from: "0.6.0"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui.git", from: "2.4.0"),
    ],
    targets: [
        .executableTarget(
            name: "Clippy",
            dependencies: [
                "ClippyCLICore",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "TOMLKit", package: "TOMLKit"),
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Dependency-free code the CLI needs (argument parser, sensitive-flag reader, history
        // bridge), so tests can import it without building the CLI and the app shares the protocol.
        .target(
            name: "ClippyCLICore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Command line tool. Named `clippy-cli` because the `Clippy` app executable would
        // collide with `clippy` in .build/ on case-insensitive volumes; make-app.sh installs
        // it as Contents/Resources/bin/clippy.
        .executableTarget(
            name: "clippy-cli",
            // Uses the system SQLite, not GRDB: it reads plain databases only and asks the app
            // for an encrypted one, so the tool needs no bundled framework and never the key.
            dependencies: ["ClippyCLICore"],
            path: "Sources/ClippyCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClippyTests",
            dependencies: [
                "Clippy",
                "ClippyCLICore",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "TOMLKit", package: "TOMLKit"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
