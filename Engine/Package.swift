// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Engine", platforms: [.iOS("18.0")],
    products: [
        .library(name: "Engine", targets: ["TorrServerKit"])
    ],
    targets: [
        .binaryTarget(
            name: "TorrServerKit",
            url:
                "https://github.com/YouROK/TorrServer/releases/download/MatriX.152/TorrServer-ios-TorrServerKit.xcframework.zip",
            checksum: "6adfa773f342aa67d4792c003c52524bdc3181a572141bd5df19898f03cfe9f1")
    ])
