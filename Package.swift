// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GuitarModeller",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "GuitarApp", targets: ["GuitarApp"])
    ],
    targets: [
        .target(name: "GuitarKit"),
        .executableTarget(name: "GuitarApp", dependencies: ["GuitarKit"]),
        .testTarget(name: "GuitarKitTests", dependencies: ["GuitarKit"])
    ]
)
