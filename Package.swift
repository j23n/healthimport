// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HealthImportKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "Coverage", targets: ["Coverage"]),
        .library(name: "HealthExport", targets: ["HealthExport"]),
        .library(name: "ImportPlan", targets: ["ImportPlan"]),
        .executable(name: "import-plan", targets: ["import-plan"]),
    ],
    targets: [
        .target(name: "Coverage", resources: [.process("coverage.json")]),
        // The system's zlib. On Linux it needs zlib1g-dev.
        .systemLibrary(name: "CZlib", providers: [.apt(["zlib1g-dev"])]),
        .target(name: "HealthExport", dependencies: ["CZlib"]),
        .target(name: "ImportPlan", dependencies: ["Coverage", "HealthExport"]),
        .executableTarget(name: "import-plan", dependencies: ["Coverage", "HealthExport", "ImportPlan"]),
        // Writes made-up exports for the tests.
        .target(name: "TestExports", dependencies: ["CZlib"], path: "Tests/TestExports"),
        .testTarget(name: "CoverageTests", dependencies: ["Coverage"]),
        .testTarget(name: "HealthExportTests", dependencies: ["HealthExport", "TestExports"]),
        .testTarget(name: "ImportPlanTests", dependencies: ["Coverage", "HealthExport", "ImportPlan", "TestExports"]),
    ]
)
