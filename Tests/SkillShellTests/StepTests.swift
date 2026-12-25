import XCTest
@testable import SkillShell
@testable import SkillShellCore

@MainActor
final class StepTests: TemporaryFolderTestCase {
    private let app = #"""
        {"fields":[{"id":"video","type":"files","label":"動画","required":true,"multiple":false,"copy":false}],
         "before":[{"label":"聞き取り中","run":["tool","before","{video}","{work}/{video.name}.srt"]}],
         "after":[{"label":"仕上げ中","run":["tool","after","{video}","{work}/{video.name}.srt"]}]}
        """#

    private func model(tool: String, claude script: String) throws -> RunModel {
        let url = try write("bin/tool", "#!/bin/bash\necho \"$@\" >> '\(folder.path)/tool.log'\n\(tool)\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let claude = try fakeClaude(script)
        let run = RunModel(skill: try skill("s", app: app), storage: storage, locate: { claude },
                           tools: [folder.appendingPathComponent("bin")])
        run.addFiles([try write("元/{work} 会議.mp4", "映像")], to: run.skill.fields[0])
        return run
    }

    func testToolsRunAroundTheAI() async throws {
        let run = try model(
            tool: #"[ "$1" = before ] && { echo "聞き取れない所: 0:12"; echo "保存先 $PWD"; printf '原文' > "$3"; } || printf 'x' > 完成.xml"#,
            claude: "ready\nsay '{\"type\":\"result\",\"is_error\":false,\"result\":\"一回目\"}'\nnext\nsay '{\"type\":\"result\",\"is_error\":false,\"result\":\"二回目\"}'\nnext")
        run.start()
        await wait(run) { $0 == .done }
        XCTAssertEqual(run.result, "一回目")
        XCTAssertEqual(Set(run.files.map(\.lastPathComponent)), ["{work} 会議.srt", "完成.xml"])
        XCTAssertTrue(run.delivered && run.files.allSatisfy { $0.deletingLastPathComponent().path == storage.downloads.path })
        let sent = ((try log()[1]["message"] as? [String: Any])?["content"] as? String) ?? ""
        XCTAssertTrue(sent.contains("中身は渡していません") && sent.contains("- {work} 会議.srt") && sent.contains("聞き取れない所: 0:12"), sent)
        XCTAssertFalse(sent.contains(folder.path), "場所は伝えない")

        run.followUp("直して")
        await wait(run) { $0 == .done }
        let calls = try String(contentsOf: folder.appendingPathComponent("tool.log"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(calls.map { $0.prefix(6) }, ["before", "after ", "after "])
        XCTAssertTrue(calls[0].contains("元/{work} 会議.mp4"), "名前に含まれる記号は置き換えない")
    }

    func testToolFailureShowsItsMessage() async throws {
        let run = try model(tool: "echo 'この動画には音声が入っていません' >&2; exit 1", claude: "ready")
        run.start()
        await wait(run) { if case .failed(let text) = $0 { return text.contains("音声が入っていません") } else { return false } }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("log").path), "AIは呼ばない")
    }

    func testCancelStopsTheTool() async throws {
        let run = try model(tool: "echo $$ > '\(folder.path)/pid'; exec sleep 30", claude: "ready")
        run.start()
        await wait(run) { _ in run.activity == "聞き取り中" && FileManager.default.fileExists(atPath: self.folder.appendingPathComponent("pid").path) }
        let pid = Int32(try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        run.cancel()
        XCTAssertEqual(run.phase, .form)
        for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotEqual(kill(pid, 0), 0)
        XCTAssertFalse(run.values["video"]!.isEmpty)
    }

    func testMissingToolAndBadDefinitions() async throws {
        let claude = try fakeClaude("ready")
        let run = RunModel(skill: try skill("s", app: app), storage: storage, locate: { claude }, tools: [])
        run.addFiles([try write("a.mp4", "x")], to: run.skill.fields[0])
        run.start()
        await wait(run) { if case .failed(let text) = $0 { return text.contains("tool") } else { return false } }
        for bad in [#""/bin/sh""#, #""tool","{unknown}""#] {
            XCTAssertThrowsError(try skill("bad", app: "{\"before\":[{\"label\":\"x\",\"run\":[\(bad)]}]}"), bad)
        }
    }

    func testProgressBarsBecomePercent() async throws {
        let bin = try write("bin/tool", "#!/bin/bash\necho '取得中…'\necho '案内 --option'\necho '取得中…'\nprintf 'model: 10%%|# | 1G\\rmodel: 55%%|## | 1G\\r'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        let runner = StepRunner(folders: [bin.deletingLastPathComponent()])
        var lines: [String] = []
        runner.onLine = { lines.append($0) }
        let finished = expectation(description: "")
        runner.run([Step(label: "x", run: ["tool"])], work: folder, fields: [], values: [:]) { outcome in
            XCTAssertEqual(try? outcome.get(), "取得中…\n案内 --option\n取得中…")
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(lines, ["取得中…", "取得中…", "取得中… 10%", "取得中… 55%"])
    }

    func testSingleFileFieldReplaces() throws {
        let run = RunModel(skill: try skill("s", app: app), storage: storage)
        let first = try write("1.mp4", ""), second = try write("2.mp4", "")
        run.addFiles([first], to: run.skill.fields[0])
        run.addFiles([second], to: run.skill.fields[0])
        XCTAssertEqual(run.values["video"], .files([second]))
    }

    func testAliasesAndLinksLeadToTheOriginal() throws {
        let run = RunModel(skill: try skill("s", app: app), storage: storage)
        let original = try write("元/1.mp4", "").resolvingSymlinksInPath()
        let alias = folder.appendingPathComponent("1 のエイリアス"), link = folder.appendingPathComponent("link.mp4")
        try URL.writeBookmarkData(original.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        for given in [alias, link] {
            run.reset()
            run.addFiles([given], to: run.skill.fields[0])
            guard case .files(let files)? = run.values["video"] else { return XCTFail() }
            XCTAssertEqual(files.map { $0.resolvingSymlinksInPath() }, [original], run.warning ?? "")
        }
    }
}
