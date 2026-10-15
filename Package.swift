// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Listen",
    // SpeechAnalyzer (transcription) and FoundationModels (rewriting) are both macOS 26+.
    platforms: [.macOS(.v26)],
    targets: [
        // Pure logic (styles, prompts, cleanup of model output). No system calls, so it
        // can be tested on its own.
        .target(
            name: "ListenKit",
            path: "Sources/ListenKit"
        ),
        .executableTarget(
            name: "Listen",
            dependencies: ["ListenKit"],
            path: "Sources/Listen",
            linkerSettings: [
                // Embed Info.plist in the binary so the microphone usage string exists even
                // when running the bare executable; without it macOS kills the process the
                // moment it opens the microphone.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "\(Context.packageDirectory)/Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(
            name: "ListenKitTests",
            dependencies: ["ListenKit"],
            path: "Tests/ListenKitTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
