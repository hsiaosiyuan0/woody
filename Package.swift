// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Woody",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Woody", targets: ["WoodyApp"]), .library(name: "WoodyCore", targets: ["WoodyCore"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.20.0")],
    targets: [
        .target(name: "WoodyCore", path: "Sources/WoodyCore"),
        .executableTarget(name: "WoodyApp", dependencies: ["WoodyCore", .product(name:"SwiftTerm",package:"SwiftTerm")], path: "Sources/WoodyApp", resources: [.copy("Resources/Editor"), .copy("Resources/Themes")])
    ],
    swiftLanguageModes: [.v5]
)
