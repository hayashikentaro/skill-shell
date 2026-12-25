import XCTest
@testable import MakeApp
@testable import SkillShellCore

final class WindowsSetTests: TemporaryFolderTestCase {
    func testToolsNeedAWindowsInstaller() throws {
        let skill = try skill("s", app: #"{"before":[{"label":"x","run":["demo-tool"]}]}"#)
        try write("skills/s/install.sh", "")
        XCTAssertThrowsError(try WindowsSet.make(skill: skill, project: folder, into: folder, url: nil)) {
            XCTAssertTrue($0.localizedDescription.contains("demo-tool") && $0.localizedDescription.contains("install.ps1"))
        }
    }

    func testIconsUseTheFirstLetter() throws {
        for (type, name, sizes) in [("com.microsoft.ico", "a.ico", [16, 32, 48, 128, 256]), ("public.png", "a.png", [256])] {
            let file = folder.appendingPathComponent(name)
            try WindowsSet.icon(type, title: "「資料」をまとめる", color: "green", sizes: sizes, to: file)
            let image = try XCTUnwrap(NSImage(contentsOf: file))
            XCTAssertEqual(Set(image.representations.map(\.pixelsWide)), Set(sizes))
        }
    }

    func testSettingsKeepSpecialCharacters() {
        XCTAssertEqual(WindowsSet.escape("要約 & $(HOME);<100%>"), "要約 &amp; %24%28HOME%29%3B&lt;100%25&gt;")
    }

    func testPromptCoversTheWindowsWay() throws {
        let skill = try skill("s", app: #"{"title":"要約","button":"まとめる","uses":["web"]}"#)
        let text = InstallSet.windowsPrompt(skill: skill, name: "要約", digest: "aaaa", program: "bbbb", url: nil)
        for part in ["Windowsアプリの「Code」", "このPCに", "aaaa", "bbbb", "Unblock-File", "詳細情報", "インターネットで調べる", "「まとめる」", "4. "] {
            XCTAssertTrue(text.contains(part), part)
        }
        for part in ["Mac", "codesign", "ditto", "5. "] { XCTAssertFalse(text.contains(part), part) }
        XCTAssertTrue(InstallSet.windowsPrompt(skill: skill, name: "要約", digest: "a", program: "b", url: "https://example.com/a.zip").contains("https://example.com/a.zip"))
    }
}
