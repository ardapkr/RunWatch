// swift-tools-version:5.9
import PackageDescription

// Foundation only: no UIKit/CoreBluetooth/CoreLocation, so it builds and tests on Linux and Windows.
let package = Package(
    name: "RunCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RunCore", targets: ["RunCore"])],
    targets: [
        .target(name: "RunCore"),
        .testTarget(name: "RunCoreTests", dependencies: ["RunCore"]),
    ]
)
