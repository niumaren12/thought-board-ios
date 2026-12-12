// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ThoughtBoardCoreChecks",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "ThoughtBoard", path: "ThoughtBoard",
                exclude: ["Capture/SpeechCaptureService.swift", "Capture/VoiceCaptureView.swift", "UI", "Resources", "Mac", "Platform",
                          "ThoughtBoardApp.swift", "Canvas/CanvasBoard.swift", "Intents"],
                sources: ["Canvas/CanvasLayoutEngine.swift", "Capture/SpeechTranscript.swift",
                          "Capture/VoiceCaptureState.swift", "Capture/QuickCaptureEntry.swift", "Data", "Appearance"]),
        .testTarget(name: "ThoughtBoardTests", dependencies: ["ThoughtBoard"], path: "ThoughtBoardTests")
    ]
)
