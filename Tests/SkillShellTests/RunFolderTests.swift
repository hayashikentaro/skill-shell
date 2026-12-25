import XCTest
@testable import SkillShellCore

final class RunFolderTests: TemporaryFolderTestCase {
    func testPromptCopiesFilesAndKeepsOriginals() throws {
        let skill = try skill()
        let first = try write("a/memo.txt", "一"), second = try write("b/memo.txt", "二")
        let run = try RunFolder(skill: skill, storage: storage)
        let prompt = try run.prompt(fields: skill.fields, values: ["request": .text(" お願い "), "files": .files([first, second])])
        XCTAssertTrue(prompt.contains("■ お願いしたいこと\nお願い"))
        XCTAssertTrue(prompt.contains("- 入力/memo.txt\n- 入力/memo 2.txt"))
        XCTAssertEqual(run.outputs(), [])

        try "変更後の文章".write(to: run.work.appendingPathComponent("入力/memo.txt"), atomically: true, encoding: .utf8)
        try "成果".write(to: run.work.appendingPathComponent("まとめ.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(Set(run.outputs().map(\.lastPathComponent)), ["memo.txt", "まとめ.md"])
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "一")

        run.cleanUp()
        XCTAssertEqual(Set(run.outputs().map(\.lastPathComponent)), ["memo.txt", "まとめ.md"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.work.appendingPathComponent("入力/memo 2.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.plugin.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testLockedFileIsReadAndCleanedUp() throws {
        let original = folder.appendingPathComponent("古い.txt")
        try XCTUnwrap("古い形式".data(using: .shiftJIS)).write(to: original)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: original.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: original.path) }
        let run = try RunFolder(skill: try skill(), storage: storage)
        _ = try run.prompt(fields: Skill.defaultFields, values: ["files": .files([original])])
        XCTAssertEqual(try String(contentsOf: run.work.appendingPathComponent("入力/古い.txt"), encoding: .utf8), "古い形式")
        run.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.root.path))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: original.path)[.immutable] as? Bool, true)
    }

    func testDeliveryNeverOverwritesTheUsersFiles() throws {
        let run = try RunFolder(skill: try skill(), storage: storage)
        let made = run.work.appendingPathComponent("完成.txt")
        func place(_ text: String) throws -> URL {
            try text.write(to: made, atomically: true, encoding: .utf8)
            return try XCTUnwrap(try run.deliver().first)
        }
        func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
        let own = try write("storage/Downloads/完成.txt", "使う人のファイル")

        let first = try place("1回目")
        XCTAssertEqual(first.lastPathComponent, "完成 2.txt")
        XCTAssertEqual(try place("直した2回目"), first, "直しは、前に入れたものと置き換える")
        XCTAssertEqual(try read(first), "直した2回目")
        try "使う人が書き足した".write(to: first, atomically: true, encoding: .utf8)
        let third = try place("さらに直した3回目")
        XCTAssertEqual(third.lastPathComponent, "完成 3.txt")
        try FileManager.default.removeItem(at: third)
        XCTAssertEqual(try place("4回目"), third)

        XCTAssertEqual(try read(own), "使う人のファイル")
        XCTAssertEqual(try read(first), "使う人が書き足した")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: storage.downloads.path)),
                       ["完成.txt", "完成 2.txt", "完成 3.txt"])
    }

    func testCleanUpRemovesEmptyRunButKeepsText() throws {
        let skill = try skill()
        let empty = try RunFolder(skill: skill, storage: storage)
        empty.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.root.path))
        let kept = try RunFolder(skill: skill, storage: storage)
        kept.keep(text: "結果")
        kept.cleanUp()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept.root.path), ["結果.txt"])
    }

    func testWordFileBecomesText() throws {
        let source = try write("元.txt", "会議は12月28日です。")
        let word = folder.appendingPathComponent("案内.docx")
        let convert = try Process.run(URL(fileURLWithPath: "/usr/bin/textutil"),
                                      arguments: ["-convert", "docx", "-inputencoding", "UTF-8", "-output", word.path, source.path])
        convert.waitUntilExit()
        let skill = try skill()
        let run = try RunFolder(skill: skill, storage: storage)
        let prompt = try run.prompt(fields: skill.fields, values: ["files": .files([word])])
        XCTAssertTrue(prompt.contains("入力/案内.docx.txt"))
        let text = try String(contentsOf: run.work.appendingPathComponent("入力/案内.docx.txt"), encoding: .utf8)
        XCTAssertTrue(text.contains("会議は12月28日です。"))
        XCTAssertEqual(run.outputs(), [])
    }

    func testOldTextBecomesUTF8() throws {
        let text = "おはようございます。大掃除は12月30日、㈱山田の髙橋さんが担当です。①軍手\r\n"
        let plain = "おはようございます。大掃除は12月30日です。\n"
        let kana = Data([0xB1, 0xB2, 0xB3, 0xB4]) // Shift_JIS の「ｱｲｳｴ」
        let cases: [(String, Data, String)] = [
            ("windows.txt", try XCTUnwrap(text.data(using: .shiftJIS)), text),
            ("表.CSV", try XCTUnwrap(text.data(using: .shiftJIS)), text),
            ("半角.txt", kana, "ｱｲｳｴ"),
            ("euc.txt", try XCTUnwrap(plain.data(using: .japaneseEUC)), plain),
            ("jis.txt", try XCTUnwrap(plain.data(using: .iso2022JP)), plain),
            ("utf16.txt", try XCTUnwrap(text.data(using: .utf16)), text),
            ("utf8.txt", Data(text.utf8), text),
            ("英語.md", Data("hello".utf8), "hello"),
            ("空.txt", Data(), ""),
        ]
        let sources = try cases.map { name, data, _ in
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            return url
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sources[0].path)
        let run = try RunFolder(skill: try skill(), storage: storage)
        _ = try run.prompt(fields: [Field(id: "f", type: .files, label: "資料")], values: ["f": .files(sources)])
        for (index, (name, data, expected)) in cases.enumerated() {
            let copy = run.work.appendingPathComponent("入力/\(name)")
            XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), expected, name)
            XCTAssertEqual(try Data(contentsOf: sources[index]), data, "元のファイルは変えない：\(name)")
        }
        XCTAssertEqual(run.outputs(), [], "直しただけの複製は、成果に数えない")

        let photo = folder.appendingPathComponent("写真.png"), broken = Data([0x89, 0x50, 0xFF, 0xFE, 0x82])
        try broken.write(to: photo)
        _ = try run.prompt(fields: [Field(id: "f", type: .files, label: "資料")], values: ["f": .files([photo])])
        XCTAssertEqual(try Data(contentsOf: run.work.appendingPathComponent("入力/写真.png")), broken)
        XCTAssertNil(OldText.utf8(Data([0x82, 0xA0, 0x82])), "途中で切れた文字は、無理に直さない")
    }

    func testRejectExplainsUnreadableFiles() throws {
        let excel = try write("表.xlsx", ""), text = try write("a.txt", "")
        let open = Field(id: "f", type: .files, label: "x")
        XCTAssertTrue(RunFolder.reject(excel, field: open, uses: [])?.contains("ExcelでPDF") == true)
        XCTAssertNil(RunFolder.reject(excel, field: open, uses: [.commands]))
        XCTAssertNil(RunFolder.reject(text, field: open, uses: []))
        XCTAssertNotNil(RunFolder.reject(text, field: Field(id: "f", type: .files, label: "x", extensions: ["pdf"]), uses: []))
        XCTAssertTrue(RunFolder.reject(folder, field: open, uses: [])?.contains("フォルダ") == true)
    }

    func testPolicyKeepsFilesInside() throws {
        let work = folder.appendingPathComponent("work"), skills = folder.appendingPathComponent("skills")
        try write("work/a.txt", ""); try write("skills/x.md", ""); try write("secret/s.txt", "")
        try FileManager.default.createSymbolicLink(at: work.appendingPathComponent("link"), withDestinationURL: folder.appendingPathComponent("secret"))
        let policy = PermissionPolicy(work: work, readable: [skills], uses: [])
        func decide(_ tool: String, _ path: String) -> Bool { policy.decide(tool: tool, input: ["file_path": path]) == .allow }
        XCTAssertTrue(decide("Write", work.path + "/新しい/b.txt"))
        XCTAssertTrue(decide("Write", "相対.txt"))
        XCTAssertFalse(decide("Write", work.path + "/../secret/new.txt"))
        XCTAssertFalse(decide("Write", work.path + "/link/new.txt"))
        XCTAssertFalse(decide("Write", work.path + "-other/new.txt"))
        XCTAssertFalse(decide("Write", skills.path + "/x.md"))
        XCTAssertTrue(decide("Read", skills.path + "/x.md"))
        XCTAssertFalse(decide("Read", folder.path + "/secret/s.txt"))
        XCTAssertFalse(decide("Write", "~/s.txt"))
    }

    func testPolicyAsksOnlyForDeclaredTools() {
        let none = PermissionPolicy(work: folder, readable: [], uses: [])
        for tool in ["Bash", "WebSearch", "WebFetch", "mcp__x__y"] {
            guard case .deny = none.decide(tool: tool, input: ["command": "ls", "url": "https://example.com"]) else {
                return XCTFail(tool)
            }
        }
        var web = PermissionPolicy(work: folder, readable: [], uses: [.web, .commands])
        guard case .ask(_, _, "example.com") = web.decide(tool: "WebFetch", input: ["url": "https://example.com/a"]) else {
            return XCTFail("確認が出ない")
        }
        web.allowedHosts = ["example.com"]
        XCTAssertEqual(web.decide(tool: "WebFetch", input: ["url": "https://example.com/b"]), .allow)
        guard case .deny = web.decide(tool: "WebFetch", input: ["url": "file:///etc/passwd"]) else { return XCTFail("file") }
        guard case .ask(_, let detail, nil) = web.decide(tool: "Bash", input: ["command": "ls", "description": "一覧"]) else {
            return XCTFail("Bash")
        }
        XCTAssertTrue(detail.contains("ls") && detail.contains("一覧"))
    }
}
