// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fuse_router",
  platforms: [.iOS("13.0")],
  products: [.library(name: "fuse-router", targets: ["fuse_router"])],
  targets: [.target(name: "fuse_router")]
)
