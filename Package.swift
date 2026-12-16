// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CopyPasta",
    platforms: [.macOS(.v14)],
    targets: [
        // sherpa-onnx C API (runtime for the local Canary speech model)
        .systemLibrary(name: "CSherpa", path: "Sources/CSherpa"),
        .executableTarget(
            name: "CopyPasta",
            dependencies: ["CSherpa"],
            path: "Sources/CopyPasta",
            linkerSettings: [
                .unsafeFlags([
                    "-Lvendor/lib",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                ])
            ]
        ),
    ]
)
