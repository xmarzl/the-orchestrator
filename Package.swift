// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Leitstand",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "Kern", path: "Sources/Kern"),
        .executableTarget(name: "Leitstand", dependencies: ["Kern", "SwiftTerm"], path: "Sources/Leitstand"),
        .executableTarget(name: "bilder", dependencies: ["Kern"], path: "Sources/bilder"),
        .executableTarget(name: "chatspike", dependencies: ["Kern"], path: "Sources/chatspike"),
    ]
)
