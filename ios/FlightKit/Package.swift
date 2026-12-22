// swift-tools-version:5.9
// Logic shared by the iPhone app, kept free of UIKit so it can be tested on a Mac:
//   swift test --package-path ios/FlightKit
import PackageDescription

let package = Package(
    name: "FlightKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "FlightKit", targets: ["FlightKit"])],
    targets: [
        .target(name: "FlightKit"),
        .testTarget(name: "FlightKitTests", dependencies: ["FlightKit"]),
    ]
)
