// swift-tools-version: 6.1
import PackageDescription
import Foundation

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "AndroidMTPManager",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(name: "AndroidMTPManager", targets: ["AndroidMTPManagerApp"])
    ],
    targets: [
        .target(
            name: "MTPBridge",
            dependencies: [],
            linkerSettings: [
                .unsafeFlags([
                    "\(packageRoot)/Vendor/libmtp/lib/libmtp.9.dylib",
                    "\(packageRoot)/Vendor/libmtp/lib/libusb-1.0.0.dylib",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path"
                ])
            ]
        ),
        .executableTarget(
            name: "AndroidMTPManagerApp",
            dependencies: ["MTPBridge"]
        )
    ]
)
