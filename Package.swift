// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "battlens",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "battlens",
            targets: ["battlens"]
        ),
    ],
    targets: [
        // libsystemd (sd-bus) plus timerfd and netlink headers for the Linux
        // observers. No pkgConfig: the module map's link line is enough on
        // Linux, and macOS never builds this target.
        .systemLibrary(name: "CBattLensLinux"),
        .executableTarget(
            name: "battlens",
            dependencies: [
                .target(name: "CBattLensLinux", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(
            name: "battlensTests",
            dependencies: ["battlens"]
        ),
    ]
)
