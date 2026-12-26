// swift-tools-version: 6.0
import PackageDescription

/// HealthKit and Objective-C's exceptions exist on Apple's platforms only.
#if canImport(Darwin)
let appleProducts: [Product] = [
    .library(name: "HealthWriter", targets: ["HealthWriter"]),
    .library(name: "ObjCExceptions", targets: ["ObjCExceptions"]),
]
let appleTargets: [Target] = [
    .target(name: "ObjCExceptions"),
    .target(name: "HealthWriter", dependencies: ["Coverage", "HealthExport", "ImportPlan", "ImportRun", "ObjCExceptions"]),
    .testTarget(name: "HealthWriterTests", dependencies: ["Coverage", "HealthExport", "HealthWriter", "ImportPlan", "TestExports"]),
]
#else
let appleProducts: [Product] = []
let appleTargets: [Target] = []
#endif

let package = Package(
    name: "HealthImportKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "Coverage", targets: ["Coverage"]),
        .library(name: "HealthExport", targets: ["HealthExport"]),
        .library(name: "ImportPlan", targets: ["ImportPlan"]),
        .library(name: "ImportRun", targets: ["ImportRun"]),
        .executable(name: "import-plan", targets: ["import-plan"]),
    ] + appleProducts,
    targets: [
        .target(name: "Coverage", resources: [.process("coverage.json")]),
        // The system's zlib. On Linux it needs zlib1g-dev.
        .systemLibrary(name: "CZlib", providers: [.apt(["zlib1g-dev"])]),
        .target(name: "HealthExport", dependencies: ["CZlib"]),
        .target(name: "ImportPlan", dependencies: ["Coverage", "HealthExport"]),
        .target(name: "ImportRun", dependencies: ["HealthExport", "ImportPlan"]),
        .executableTarget(name: "import-plan", dependencies: ["Coverage", "HealthExport", "ImportPlan"]),
        // Writes made-up exports for the tests.
        .target(name: "TestExports", dependencies: ["CZlib"], path: "Tests/TestExports"),
        .testTarget(name: "CoverageTests", dependencies: ["Coverage"]),
        .testTarget(name: "HealthExportTests", dependencies: ["HealthExport", "TestExports"]),
        .testTarget(name: "ImportPlanTests", dependencies: ["Coverage", "HealthExport", "ImportPlan", "TestExports"]),
        .testTarget(name: "ImportRunTests", dependencies: ["Coverage", "HealthExport", "ImportPlan", "ImportRun", "TestExports"]),
    ] + appleTargets
)
