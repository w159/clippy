// swift-tools-version:6.1
// GRDB 7.12.1, edited only as its own "GRDB+SQLCipher" comments say, so it links
// SQLCipher instead of the system SQLite. See Vendor/README.md before updating.
import PackageDescription

let codec = "SQLITE_HAS_CODEC"

let package = Package(
    name: "GRDB",
    platforms: [.macOS(.v10_15)],
    products: [
        .library(name: "GRDB", targets: ["GRDB"]),
    ],
    dependencies: [
        // Exact: the encrypted file format and this library move together.
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift.git", exact: "4.22.0"),
    ],
    targets: [
        .target(
            name: "GRDBSQLCipher",
            dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift")]
        ),
        .target(
            name: "GRDB",
            dependencies: [
                .product(name: "SQLCipher", package: "SQLCipher.swift"),
                .target(name: "GRDBSQLCipher"),
            ],
            path: "GRDB",
            resources: [.copy("PrivacyInfo.xcprivacy")],
            cSettings: [.define(codec)],
            swiftSettings: [
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_ENABLE_SNAPSHOT"),
                .define(codec),
                .define("SQLCipher"),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]),
    ],
    swiftLanguageModes: [.v6]
)
