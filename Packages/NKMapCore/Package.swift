// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NKMapCore",
    platforms: [
        .iOS(.v18),   // Compatible from iOS 18 up through iOS 26 Liquid Glass SDK
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "NKMapCoreSwift",
            targets: ["NKMapCoreSwift"]
        ),
        .library(
            name: "NKLiveActivityShared",
            targets: ["NKLiveActivityShared"]
        )
    ],
    targets: [
        .target(
            name: "NKMapCore",
            path: "Sources/NKMapCore",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("include"),
                .unsafeFlags(["-O3"], .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "NKMapCoreSwift",
            dependencies: ["NKMapCore"],
            path: "Sources/NKMapCoreSwift",
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        ),
        .target(
            name: "NKLiveActivityShared",
            path: "Sources/NKLiveActivityShared"
        )
    ],
    cxxLanguageStandard: .cxx20
)
