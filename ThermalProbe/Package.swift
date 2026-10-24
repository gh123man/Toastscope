// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ThermalProbe", platforms: [.iOS(.v17), .macOS(.v14)], products: [
    .library(name: "ThermalProbeCore", targets: ["ThermalProbeCore"]),
    .library(name: "P2CameraKit", targets: ["P2CameraKit"])
], targets: [
    .target(name: "ThermalProbeCore"),
    .target(name: "ThermalBurst"),
    .target(name: "P2DriverTransport", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
    .target(name: "P2CameraKit", dependencies: ["ThermalProbeCore", "P2DriverTransport"]),
    .testTarget(name: "ThermalProbeTests", dependencies: ["ThermalProbeCore", "P2CameraKit", "ThermalBurst"])
])
