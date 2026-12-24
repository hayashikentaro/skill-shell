// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SkillShell",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SkillShellCore"),
        // すべてのアプリに共通のひな形。
        .executableTarget(name: "SkillShell", dependencies: ["SkillShellCore"]),
        // ひな形とスキルから、1つのアプリを組み立てる道具。配るアプリには入らない。
        .executableTarget(name: "MakeApp", dependencies: ["SkillShellCore"]),
        .testTarget(name: "SkillShellTests", dependencies: ["SkillShellCore", "SkillShell", "MakeApp"]),
    ]
)
