// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SkillShell",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SkillShellCore"),
        .executableTarget(name: "SkillShell", dependencies: ["SkillShellCore"]),
        .testTarget(name: "SkillShellTests", dependencies: ["SkillShellCore", "SkillShell"]),
    ]
)
