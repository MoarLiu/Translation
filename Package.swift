// swift-tools-version: 6.0
import PackageDescription

let developerFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let developerLibraries = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

let package = Package(
    name: "Translation",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(name: "Translation", targets: ["Translation"])
    ],
    targets: [
        .target(
            name: "TranslationCore",
            path: "macos-menu-bar",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Combine"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "Translation",
            dependencies: ["TranslationCore"],
            path: "macos-app",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "TranslationCoreTests",
            dependencies: ["TranslationCore"],
            path: "Tests",
            swiftSettings: [
                .unsafeFlags(["-F", developerFrameworks])
            ],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Combine"),
                .linkedFramework("SwiftUI"),
                .unsafeFlags([
                    "-F", developerFrameworks,
                    "-Xlinker", "-rpath", "-Xlinker", developerFrameworks,
                    "-Xlinker", "-rpath", "-Xlinker", developerLibraries
                ])
            ]
        )
    ]
)
