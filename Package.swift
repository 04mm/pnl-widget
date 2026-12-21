// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PNLWidget",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "PNLWidgetApp", targets: ["PNLWidgetApp"]),
        .library(name: "PNLStatsWidget", targets: ["PNLStatsWidget"]),
    ],
    targets: [
        .target(
            name: "Shared",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PNLWidgetApp",
            dependencies: ["Shared"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PNLStatsWidget",
            dependencies: ["Shared"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            // Works around xtool issue #313: without this the linker strips the widget's
            // entry point and the widget never shows up in the widget gallery.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_main"])]
        ),
    ]
)
