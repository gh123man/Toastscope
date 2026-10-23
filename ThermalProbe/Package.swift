// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ThermalProbe", platforms: [.iOS(.v17), .macOS(.v14)], products: [.library(name: "ThermalProbeCore", targets: ["ThermalProbeCore"])], targets: [.target(name: "ThermalProbeCore"), .testTarget(name: "ThermalProbeTests", dependencies: ["ThermalProbeCore"])])
