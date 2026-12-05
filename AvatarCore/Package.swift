// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AvatarCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "AvatarCore", targets: ["AvatarCore"])],
    targets: [
        .target(name: "AvatarCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "AvatarCoreTests", dependencies: ["AvatarCore"])
    ]
)
