// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ReaderKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "ReaderKit", targets: ["ReaderKit"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20")
    ],
    targets: [
        .target(name: "ReaderKit", dependencies: [
            .product(name: "ZIPFoundation", package: "ZIPFoundation")
        ], resources: [.copy("Dictionary")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "ReaderKitTests", dependencies: [
            "ReaderKit", .product(name: "ZIPFoundation", package: "ZIPFoundation")
        ], resources: [.copy("Fixtures")])
    ]
)
