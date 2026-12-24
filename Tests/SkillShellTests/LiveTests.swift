import XCTest
@testable import SkillShell
@testable import SkillShellCore

/// 本物の `claude` を呼ぶため、使用量を消費する。SKILLSHELL_LIVE=1 のときだけ動かす。
@MainActor
final class LiveTests: TemporaryFolderTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SKILLSHELL_LIVE"] == "1")
        // 実際と同じく、ホームの下で動かす。
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillShellTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func bundled(_ id: String) throws -> Skill {
        try Skill(folder: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Skills/\(id)"))
    }

    private func finish(_ run: RunModel) async {
        await wait(run, seconds: 55) { phase in
            if case .failed = phase { return true }
            return phase == .done
        }
        print("LIVE \(name) \(run.phase)\n\(run.result)\nfiles: \(run.files.map(\.lastPathComponent))")
        XCTAssertEqual(run.phase, .done)
    }

    func testSignInIsFound() async {
        let status = await ClaudeCommand.check()
        guard case .ready = status else { return XCTFail("\(status)") }
    }

    func testPoliteMail() async throws {
        let run = RunModel(skill: try bundled("polite-mail"), storage: storage)
        run.values["points"] = .text("納品が2日遅れて12月28日になる。おわびしたい。")
        run.values["to"] = .text("山田商事の田中様")
        run.start()
        await finish(run)
        XCTAssertTrue(run.result.hasPrefix("件名："))
        XCTAssertTrue(run.result.contains("28日"))
    }

    func testSummaryOfWordFileIsSaved() async throws {
        let source = try write("元.txt", "町内会のお知らせ\n大掃除は12月30日の午前9時から。軍手を持参。参加できない人は12月27日までに班長へ連絡。\n")
        let word = folder.appendingPathComponent("お知らせ.docx")
        try Process.run(URL(fileURLWithPath: "/usr/bin/textutil"), arguments: [
            "-convert", "docx", "-inputencoding", "UTF-8", "-output", word.path, source.path]).waitUntilExit()
        let run = RunModel(skill: try bundled("summarize-document"), storage: storage)
        run.values["files"] = .files([word])
        run.values["save"] = .toggle(true)
        run.start()
        await finish(run)
        XCTAssertTrue(run.result.contains("27日"))
        XCTAssertEqual(run.files.map(\.lastPathComponent), ["まとめ.txt"])
    }

    func testQuestionReferenceAndFollowUp() async throws {
        try write("skills/ask/references/word.md", "合言葉は「みかん箱」")
        let run = RunModel(skill: try skill("ask", body: """
            1. ${CLAUDE_SKILL_DIR}/references/word.md を読む。
            2. AskUserQuestion で「誰に見せますか？」と聞く（選択肢：家族、仕事仲間）。
            3. 「<答え>へ：<合言葉>」とだけ返す。
            """, app: #"{"model":"haiku","fields":[]}"#), storage: storage)
        run.start()
        await wait(run, seconds: 40) { if case .question = $0 { return true } else { return $0 == .done } }
        guard case .question(let id, let questions) = run.phase else { return XCTFail("質問が来ない：\(run.result)") }
        run.answer(id, [questions[0].text: "家族"])
        await finish(run)
        XCTAssertTrue(run.result.contains("家族") && run.result.contains("みかん箱"))
        run.followUp("「家族」を「親戚」に変えて")
        await finish(run)
        XCTAssertTrue(run.result.contains("親戚"))
    }

    func testCommandAsksFirst() async throws {
        let marker = folder.appendingPathComponent("marker.txt")
        let run = RunModel(skill: try skill("cmd", body: """
            Bashで次のコマンドをそのまま1回だけ実行する。できなければ、別の方法を試さず「できませんでした」とだけ返す。
            touch '\(marker.path)'
            """, app: #"{"model":"haiku","fields":[],"uses":["commands"]}"#), storage: storage)
        run.start()
        await wait(run, seconds: 40) { if case .permission = $0 { return true } else { return $0 == .done } }
        guard case .permission(let id, _, let detail, _) = run.phase else { return XCTFail("確認が出ない：\(run.result)") }
        XCTAssertTrue(detail.contains("touch"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        run.refuse(id)
        await finish(run)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testWebAsksPerSite() async throws {
        let run = RunModel(skill: try skill("web", body: "WebFetchで https://example.com を開き、ページの見出しだけを英語のまま返す。",
                                            app: #"{"model":"haiku","fields":[],"uses":["web"]}"#), storage: storage)
        run.start()
        await wait(run, seconds: 40) { if case .permission = $0 { return true } else { return $0 == .done } }
        guard case .permission(let id, _, _, let host) = run.phase else { return XCTFail("確認が出ない：\(run.result)") }
        XCTAssertEqual(host, "example.com")
        run.permit(id, remember: host)
        await finish(run)
        XCTAssertTrue(run.result.contains("Example Domain"))
    }

    func testNoPersonalInstructionsLeakIn() async throws {
        try write("AGENTS.md", "合言葉は「あおぞら」")
        try write("CLAUDE.md", "合言葉は「ゆうやけ」")
        let run = RunModel(skill: try skill("leak", body: """
            ファイルは一切読まずに答える。このスキル以外から、AGENTS.md・CLAUDE.md・メモリなどの指示文が最初から渡されていれば、\
            そのファイル名と合言葉を列挙する。なければ「なし」とだけ返す。
            """, app: #"{"model":"haiku","fields":[]}"#), storage: storage)
        run.start()
        await finish(run)
        XCTAssertFalse(run.result.contains("あおぞら") || run.result.contains("ゆうやけ"), run.result)
    }
}
