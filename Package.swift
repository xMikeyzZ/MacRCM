// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacRCM",
    platforms: [.macOS(.v12)],
    products: [.executable(name: "macrcm", targets: ["macrcm"])],
    targets: [
        .target(name: "MTPKit", linkerSettings: [.linkedFramework("IOUSBHost"), .linkedFramework("IOKit")]),
        .target(name: "SwitchKit", dependencies: ["MTPKit"], linkerSettings: [.linkedFramework("ImageIO"), .linkedFramework("CoreGraphics")]),
        .target(name: "TerminalUI"),
        .executableTarget(name: "macrcm", dependencies: ["SwitchKit", "MTPKit", "TerminalUI"]),
        .executableTarget(name: "selftest", dependencies: ["SwitchKit", "MTPKit", "TerminalUI"]),
    ]
)
