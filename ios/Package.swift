// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VideoReviewer",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "VideoReviewerCore", targets: ["VideoReviewerCore"])
    ],
    targets: [
        .target(name: "VideoReviewerCore"),
        .testTarget(name: "VideoReviewerCoreTests", dependencies: ["VideoReviewerCore"])
    ]
)
