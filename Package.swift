// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CuipiCleaner",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CuipiCleaner", targets: ["CuipiCleaner"])
    ],
    targets: [
        .executableTarget(
            name: "CuipiCleaner",
            path: "Sources/CuipiCleaner"
        )
    ]
)
