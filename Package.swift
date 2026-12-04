// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ToDooray",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ToDoorayApp", targets: ["ToDoorayApp"]),
    ],
    targets: [
        .target(name: "DooraySync"),
        .target(name: "ToDoorayApp", dependencies: ["DooraySync", "Briefing"], resources: [.copy("Resources/AppIconArt.png")]),
        .target(name: "Briefing", dependencies: ["DooraySync"], resources: [.copy("Prompts")]),
        .testTarget(name: "DooraySyncTests", dependencies: ["DooraySync"]),
        .testTarget(name: "ToDoorayAppTests", dependencies: ["ToDoorayApp", "DooraySync"]),
        .testTarget(name: "BriefingTests", dependencies: ["Briefing"]),
    ]
)
