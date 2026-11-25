// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Woody",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Woody", targets: ["WoodyApp"]), .library(name: "WoodyCore", targets: ["WoodyCore"])],
    dependencies: [],
    targets: [
        .target(name: "WoodyCore", path: "Sources/WoodyCore"),
        .executableTarget(name: "WoodyApp", dependencies: ["WoodyCore"], path: "Sources/WoodyApp", resources: [.copy("Resources/Editor"), .copy("Resources/Themes")])
    ],
    swiftLanguageModes: [.v5]
)
