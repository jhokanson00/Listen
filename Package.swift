// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Listen",
    // SpeechAnalyzer (transcription) and FoundationModels (rewriting) are both macOS 26+.
    platforms: [.macOS(.v26)],
    dependencies: [
        // Updates. Pinned to an exact version; SwiftPM checks the binary's checksum.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
    ],
    targets: [
        // Styles, instructions, the on-device rewrite and the checks on its output. Shared
        // by the app and the eval tool; the unit tests cover the parts that need no model.
        .target(
            name: "ListenKit",
            path: "Sources/ListenKit"
        ),
        .executableTarget(
            name: "Listen",
            dependencies: ["ListenKit", .product(name: "Sparkle", package: "Sparkle")],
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
                    // Sparkle.framework is copied into Contents/Frameworks by build-app.sh.
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                ])
            ]
        ),
        // Runs dictation fixtures (or the app's opt-in test log) through the real rewrite
        // and checks the output: `swift run -c release ListenEval --help`.
        .executableTarget(
            name: "ListenEval",
            dependencies: ["ListenKit"],
            path: "Sources/ListenEval"
        ),
        .testTarget(
            name: "ListenKitTests",
            dependencies: ["ListenKit"],
            path: "Tests/ListenKitTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
