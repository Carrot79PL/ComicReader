// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ComicTranslatorMac",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ComicKit", targets: ["ComicKit"]),
        .executable(name: "comictr", targets: ["comictr"]),
        .executable(name: "ComicTranslator", targets: ["ComicApp"]),
    ],
    targets: [
        .target(name: "ComicKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "comictr", dependencies: ["ComicKit"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "ComicApp", dependencies: ["ComicKit"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
