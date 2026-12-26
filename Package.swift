// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HealthImportKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "Coverage", targets: ["Coverage"])],
    targets: [
        .target(name: "Coverage", resources: [.process("coverage.json")]),
        .testTarget(name: "CoverageTests", dependencies: ["Coverage"]),
    ]
)
