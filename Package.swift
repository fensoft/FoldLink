// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "FoldLink",
    platforms: [.macOS(.v26)],
    products: [.library(name: "FoldLinkCore", targets: ["FoldLinkCore"]), .executable(name: "foldlink_bindmount", targets: ["foldlink_bindmount"])],
    targets: [.target(name: "FoldLinkCore"), .executableTarget(name: "foldlink_bindmount", dependencies: ["FoldLinkCore"]), .target(name: "FoldLinkFS", path: "Extension", exclude: ["Info.plist", "FoldLink.entitlements", "FoldLinkExtension.swift", "LICENSE.txt"]), .testTarget(name: "FoldLinkCoreTests", dependencies: ["FoldLinkCore", "FoldLinkFS"])],
    swiftLanguageModes: [.v5]
)
