// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fuse_widgets",
  platforms: [.iOS("12.0")],
  products: [.library(name: "fuse-widgets", targets: ["fuse_widgets"])],
  targets: [.target(name: "fuse_widgets")]
)
