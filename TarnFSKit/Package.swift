// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "TarnFSKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TarnFSKit", targets: ["TarnFSKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-runtime", exact: "1.12.2"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", exact: "1.4.0"),
        // Linux only: Apple platforms have CryptoKit.
        .package(url: "https://github.com/apple/swift-crypto", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "TarnFSKit",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ]
        ),
        .testTarget(name: "TarnFSKitTests", dependencies: ["TarnFSKit"]),
    ]
)
