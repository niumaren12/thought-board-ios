// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ThoughtBoardCoreChecks",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "ThoughtBoard", path: "ThoughtBoard",
                exclude: ["Capture", "UI", "Resources", "ThoughtBoardApp.swift", "Canvas/CanvasBoard.swift"],
                sources: ["Canvas/CanvasLayoutEngine.swift", "Data"]),
        .testTarget(name: "ThoughtBoardTests", dependencies: ["ThoughtBoard"], path: "ThoughtBoardTests")
    ]
)
