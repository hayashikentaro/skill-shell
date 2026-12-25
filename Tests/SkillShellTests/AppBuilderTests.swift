import XCTest
@testable import MakeApp
@testable import SkillShellCore

final class AppBuilderTests: TemporaryFolderTestCase {
    private var template: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("SkillShell")
    }

    private func info(_ app: URL) -> NSDictionary? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    }

    func testEachSkillBecomesItsOwnApp() throws {
        let out = folder.appendingPathComponent("out")
        let mail = try AppBuilder.build(skill: skill("mail", app: #"{"title":"メール","symbol":"envelope.fill","color":"blue","version":"1.2"}"#),
                                        template: template, into: out)
        let memo = try AppBuilder.build(skill: skill("memo", app: #"{"title":"メモ"}"#), template: template, into: out)
        XCTAssertEqual(mail.lastPathComponent, "メール.app")
        XCTAssertEqual(info(mail)?["CFBundleName"] as? String, "メール")
        XCTAssertEqual(info(mail)?["CFBundleShortVersionString"] as? String, "1.2")
        XCTAssertNotEqual(info(mail)?["CFBundleIdentifier"] as? String, info(memo)?["CFBundleIdentifier"] as? String)
        XCTAssertEqual(try Skill.bundled(in: mail.appendingPathComponent("Contents/Resources")).id, "mail")
        XCTAssertNotNil(NSImage(contentsOf: mail.appendingPathComponent("Contents/Resources/AppIcon.icns")))
    }

    func testPrivateFilesStayOutAndLinksBecomeFiles() throws {
        try write("shared/guide.md", "共通の資料")
        for name in [".env", ".git/config", "tool/__pycache__/a.pyc", "tool/.python-version", "tool/run.sh"] { try write("skills/demo/\(name)", "x") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("skills/demo/tool/run.sh").path)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("skills/demo/references"),
                                                   withDestinationURL: folder.appendingPathComponent("shared"))
        let app = try AppBuilder.build(skill: skill(app: #"{"title":"道具"}"#), template: template, into: folder)
        let inside = app.appendingPathComponent("Contents/Resources/Skill/demo")
        XCTAssertEqual(Set(FileManager.default.enumerator(atPath: inside.path)!.compactMap { $0 as? String }),
                       ["SKILL.md", "app.json", "references", "references/guide.md", "tool", "tool/.python-version", "tool/run.sh"])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: inside.appendingPathComponent("tool/run.sh").path))
        XCTAssertFalse(FileManager.default.isExecutableFile(atPath: inside.appendingPathComponent("SKILL.md").path))
    }

    func testRebuildUpdatesInPlace() throws {
        for version in ["1.0", "1.1"] {
            let app = try AppBuilder.build(skill: skill(app: #"{"title":"道具","version":"\#(version)"}"#), template: template, into: folder)
            XCTAssertEqual(info(app)?["CFBundleShortVersionString"] as? String, version)
        }
    }

    func testNeverReplacesOtherApps() throws {
        let marker = try write("道具.app/Contents/大事.txt", "x")
        XCTAssertThrowsError(try AppBuilder.build(skill: skill("a", app: #"{"title":"道具"}"#), template: template, into: folder))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        let out = folder.appendingPathComponent("out")
        let first = try AppBuilder.build(skill: skill("a", app: #"{"title":"道具"}"#), template: template, into: out)
        XCTAssertThrowsError(try AppBuilder.build(skill: skill("b", app: #"{"title":"道具"}"#), template: template, into: out))
        XCTAssertEqual(try Skill.bundled(in: first.appendingPathComponent("Contents/Resources")).id, "a")
    }
}
