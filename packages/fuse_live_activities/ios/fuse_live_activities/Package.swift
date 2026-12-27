// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fuse_live_activities",
  platforms: [.iOS("15.0")],
  products: [.library(name: "fuse-live-activities", targets: ["fuse_live_activities"])],
  targets: [.target(name: "fuse_live_activities")]
)
