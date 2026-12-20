// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Gaze",
    platforms: [.macOS(.v14)],
    products: [
        // A droplet is a loadable bundle, so its product is a dynamic library.
        // Do not make it static: the app already carries DroppyKit, and a
        // second copy inside the droplet gives the same type two metadata
        // records, which fails every cast between them.
        .library(name: "Gaze", type: .dynamic, targets: ["Gaze"])
    ],
    dependencies: [
        // The same version as kit.minAPI in droplet.json: the oldest DroppyKit
        // the droplet uses. `droppykit update --raise` moves both.
        .package(url: "https://gitlab.com/droppyformac1/droppykit.git", from: "1.36.0") // droppykit:preview-sdk
    ],
    targets: [
        .target(
            name: "Gaze",
            dependencies: [.product(name: "DroppyKit", package: "droppykit")],
            // `droppykit build` compiles the catalog into the bundle, where
            // String(dropletLocalized:) reads it; SwiftPM must not treat it
            // as a resource of its own.
            exclude: ["Localizable.xcstrings"]
        ),
        .executableTarget(
            name: "GazeHarness",
            dependencies: [
                "Gaze",
                .product(name: "DroppyKitHarness", package: "droppykit")
            ]
        )
    ]
)
