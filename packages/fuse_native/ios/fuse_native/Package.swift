// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fuse_native",
  platforms: [.iOS("13.0")],
  products: [.library(name: "fuse-native", targets: ["fuse_native"])],
  targets: [.target(name: "fuse_native")]
)
