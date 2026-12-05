// swift-tools-version:5.9
// Linux tests for the parts of Lumigram that need none of Telegram's modules (`swift test` in this folder; CI runs
// it in .github/workflows/lumigram-pgp.yml). The app itself is built by Bazel from the BUILD files.
import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

/// A target made of a few files from a folder that holds others too: everything else in it is excluded.
func target(_ name: String, dependencies: [Target.Dependency] = [], path: String, sources: [String]) -> Target {
    let all = FileManager.default.enumerator(atPath: root.appendingPathComponent(path).path)?.compactMap { $0 as? String } ?? []
    let excluded = all.filter { file in
        !sources.contains { $0 == file || $0.hasPrefix(file + "/") } && !sources.contains { file.hasPrefix($0 + "/") }
    }
    let topmost = excluded.filter { file in !excluded.contains { file.hasPrefix($0 + "/") } }
    return .target(name: name, dependencies: dependencies, path: path, exclude: topmost, sources: sources)
}

let package = Package(
    name: "LumigramTests",
    targets: [
        // ImageIO isn't on Linux; the shim stands in for the one value LumigramCore reads from Metadata.swift.
        target("LumigramBase", path: ".", sources: [
            "LumigramBase/Sources/EncryptedChats.swift",
            "LumigramBase/Sources/LumigramDefaults.swift",
            "LumigramBase/Sources/SpeedBoost.swift",
            "Tests/Shims/Metadata.swift",
        ]),
        .target(name: "LumigramText", path: "LumigramText/Sources"),
        target("LumigramHooks", dependencies: ["LumigramBase"], path: "LumigramHooks", sources: ["Sources"]),
        target("LumigramCore", dependencies: ["LumigramBase", "LumigramHooks", "LumigramText"], path: "LumigramCore", sources: ["Sources"]),
        // The parts of LumigramPGP without the Rust core: rules, own keys, the contacts store and how devices sync it.
        target("LumigramEncryptionRules", dependencies: ["LumigramBase", "LumigramHooks", "LumigramText", "LumigramCore"], path: "LumigramPGP/Sources/Keys", sources: [
            "LumigramEncryptionRules.swift",
            "LumigramEncryptionContacts.swift",
            "LumigramEncryptionSync.swift",
            "LumigramShownMessages.swift",
            "LumigramMediaDetails.swift",
            "LumigramTextEntities.swift",
            "LumigramVerifyNote.swift",
        ]),
        .testTarget(
            name: "LumigramTextTests",
            dependencies: ["LumigramText"],
            path: "Tests/LumigramTextTests"
        ),
        .testTarget(
            name: "LumigramCoreTests",
            dependencies: ["LumigramCore", "LumigramBase", "LumigramText"],
            path: "Tests/LumigramCoreTests"
        ),
        .testTarget(
            name: "LumigramEncryptionTests",
            dependencies: ["LumigramEncryptionRules", "LumigramBase", "LumigramText", "LumigramCore"],
            path: "Tests/LumigramEncryptionTests"
        ),
    ]
)
