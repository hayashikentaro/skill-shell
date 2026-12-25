import XCTest
@testable import MakeApp
@testable import SkillShellCore

final class InstallSetTests: TemporaryFolderTestCase {
    private var template: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("SkillShell")
    }

    private func make(_ skill: Skill, url: String? = nil) throws -> (folder: URL, prompt: String) {
        let out = folder.appendingPathComponent("out")
        let app = try AppBuilder.build(skill: skill, template: template, into: out)
        let set = try InstallSet.make(app: app, skill: skill, into: out, url: url)
        return (set, try String(contentsOf: set.appendingPathComponent(InstallSet.promptName), encoding: .utf8))
    }

    func testSetHoldsAppAndMatchingPrompt() throws {
        let skill = try skill("memo", app: #"{"title":"メモを整える","summary":"メモを読みやすくします。","button":"整える"}"#)
        let (set, prompt) = try make(skill)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: set.path)), ["メモを整える.zip", InstallSet.promptName])
        let zip = set.appendingPathComponent("メモを整える.zip")
        for text in [try InstallSet.digest(of: zip), skill.appID, "メモを整える.app", "「整える」ボタン", "メモを読みやすくします。", "もう受け取っています"] {
            XCTAssertTrue(prompt.contains(text), text)
        }
        XCTAssertFalse(prompt.contains(NSHomeDirectory()), "作った人のフォルダの場所を入れない")
        XCTAssertFalse(prompt.contains("インターネットで調べる"))

        // 受け取った側と同じ開き方で、壊れずに取り出せる。
        let opened = folder.appendingPathComponent("opened")
        for (tool, arguments) in [("/usr/bin/ditto", ["-x", "-k", zip.path, opened.path]),
                                  ("/usr/bin/codesign", ["--verify", "--strict", opened.appendingPathComponent("メモを整える.app").path])] {
            let process = try Process.run(URL(fileURLWithPath: tool), arguments: arguments)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, tool)
        }
        // zipが自動で開かれ、アプリだけが残ったときの確かめ方も合っている。
        let program = opened.appendingPathComponent("メモを整える.app/Contents/MacOS/SkillShell")
        XCTAssertTrue(prompt.contains(try InstallSet.digest(of: program)))
    }

    func testPromptNamesTheDownloadPlaceAndAbilities() throws {
        let (_, prompt) = try make(try skill("w", app: #"{"title":"調べもの","uses":["web"]}"#), url: "https://example.com/a.zip")
        XCTAssertTrue(prompt.contains("https://example.com/a.zip") && prompt.contains("curl -fL"))
        XCTAssertTrue(prompt.contains("インターネットで調べる"))
        XCTAssertFalse(prompt.contains("もう受け取っています"))
    }

    func testToolsNeedAnInstaller() throws {
        let app = #"{"title":"道具つき","setup":"約30MBを取得します。","before":[{"label":"x","run":["mytool"]}]}"#
        XCTAssertThrowsError(try make(try skill("t", app: app))) { XCTAssertTrue($0.localizedDescription.contains("mytool")) }
        try write("skills/t/install.sh", "#!/bin/bash\n")
        let (set, prompt) = try make(try skill("t", app: app))
        XCTAssertTrue(prompt.contains("約30MBを取得します。") && prompt.contains("「準備をはじめる」"))
        XCTAssertFalse(prompt.contains("install.sh"), "入れる手順は、貼る人に見せない")
        let inside = set.deletingLastPathComponent().appendingPathComponent("道具つき.app/Contents/Resources/Skill/t/install.sh")
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    /// 決めた順に答えを返す偽の `claude`。
    private func fake(_ answers: [String]) throws -> URL {
        for (index, answer) in answers.enumerated() {
            let body: [String: Any] = ["structured_output": try JSONSerialization.jsonObject(with: Data(answer.utf8))]
            try write("answers/\(index + 1)", String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self))
        }
        let url = try write("fake-claude", """
            #!/bin/bash
            cat >> '\(folder.path)/asked'
            echo x >> '\(folder.path)/count'
            cat "\(folder.path)/answers/$(($(wc -l < '\(folder.path)/count')))"
            """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testDraftIsCheckedBeforeSaving() throws {
        let target = try skill("draft").folder
        let claude = try fake([
            #"{"ok":true,"reason":"","app_json":"{\"title\":\"案\",\"symbol\":\"no.such.symbol\"}"}"#,
            #"{"ok":true,"reason":"","app_json":"{\"title\":\"案\",\"uses\":[\"commands\"]}"}"#,
            #"{"ok":true,"reason":"","app_json":"{\"title\":\"よい案\"}"}"#,
        ])
        try ManifestDrafter.draft(for: target, guide: "書き方", claude: claude)
        XCTAssertEqual(try Skill(folder: target).title, "よい案")
        let asked = try String(contentsOf: folder.appendingPathComponent("asked"), encoding: .utf8)
        XCTAssertTrue(asked.contains("no.such.symbol") && asked.contains("書き方"))
    }

    func testUnsuitableSkillIsLeftAlone() throws {
        let target = try skill("no").folder
        let claude = try fake([#"{"ok":false,"reason":"機器が必要です。","app_json":""}"#])
        XCTAssertThrowsError(try ManifestDrafter.draft(for: target, guide: "", claude: claude)) {
            XCTAssertTrue($0.localizedDescription.contains("機器が必要です。"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent("app.json").path))
    }
}
