// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnapMark",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SnapMark",
            path: "Sources/SnapMark",
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
