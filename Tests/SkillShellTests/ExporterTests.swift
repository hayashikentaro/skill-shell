import XCTest
@testable import SkillShell
@testable import SkillShellCore

final class ExporterTests: TemporaryFolderTestCase {
    private func hostApp() throws -> URL {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("SkillShell")
        let app = folder.appendingPathComponent("本体.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: binary, to: macOS.appendingPathComponent("SkillShell"))
        try write("本体.app/Contents/Resources/Skills/other/SKILL.md", "---\nname: other\n---\n")
        let info: NSDictionary = ["CFBundleExecutable": "SkillShell", "CFBundleIdentifier": "local.skillshell.app",
                                  "CFBundleName": "本体", "CFBundlePackageType": "APPL", "CFBundleIconFile": "AppIcon"]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func verify(_ app: URL) throws -> Int32 {
        let check = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["--verify", "--strict", app.path])
        check.waitUntilExit()
        return check.terminationStatus
    }

    func testExportMakesSignedSingleSkillApp() throws {
        let skill = try skill("道具", app: #"{"title":"わたしの道具","symbol":"envelope.fill","color":"blue"}"#)
        let target = folder.appendingPathComponent("わたしの道具.app")
        let host = try hostApp()
        for _ in 1...2 { // 2回目は、前に作ったものを置き換える。
            try AppExporter.export(skill: skill, from: host, to: target)
            let info = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
            XCTAssertEqual(info?[AppModel.skillKey] as? String, "道具")
            XCTAssertEqual(info?["CFBundleName"] as? String, "わたしの道具")
            XCTAssertNotEqual(info?["CFBundleIdentifier"] as? String, "local.skillshell.app")
            let skills = target.appendingPathComponent("Contents/Resources/Skills").path
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: skills), ["道具"])
            XCTAssertNotNil(NSImage(contentsOf: target.appendingPathComponent("Contents/Resources/AppIcon.icns")))
            XCTAssertEqual(try verify(target), 0)
        }
    }

    func testExportNeverReplacesOtherApps() throws {
        let marker = try write("別のアプリ.app/Contents/大事.txt", "x")
        let target = folder.appendingPathComponent("別のアプリ.app")
        XCTAssertThrowsError(try AppExporter.export(skill: try skill(), from: try hostApp(), to: target))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }
}
